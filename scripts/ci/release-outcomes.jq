# The collector authenticates Actions history; reconciliation authenticates
# receipts, proof of no writes, and completions. Keep those inputs independent.
def queued:
    (.status|IN("queued","requested","pending","waiting")) and
    all(.jobs[]; .status|IN("queued","requested","pending","waiting"));

def failed: .status=="completed" and (.conclusion|IN("failure","cancelled"));
def passed: .status=="completed" and .conclusion=="success";

def gate($name):
    [.jobs[] | select(.name==$name)] |
    if length>1 then error("ambiguous \($name) job") else first // null end;

def mutation:
    .name|test("^(registry-(0[1-9]|1[0-4])|git-final)\\z");

def skipped_mutations($steps):
    [.steps[] | select(mutation)] |
    sort_by(.number) |
    map(.name) == ([range(1;15) | "registry-\(if .<10 then "0" else "" end)\(.)"] + ["git-final"]) and
    map(.number) == $steps and all(.[]; .status=="completed" and .conclusion=="skipped");

# Reconciliation verifies receipt contents; the cited steps must exist in
# this authenticated writer job, rather than just the job ID matching.
def cited_steps($steps):
    [.steps[] | select(.status=="completed") | .number] as $completed |
    ($steps | type=="array" and length>0 and (unique|length)==length) and
    all($steps[]; . as $number | any($completed[]; .==$number));

# An omitted job is retained on a failed-job rerun. An executed replacement
# governs that attempt, but cannot erase the original validation entitlement.
def executions:
    [ .run.attempts[] | select(queued|not) ] |
    [ foreach .[] as $attempt ({}; {
        build: (($attempt|gate("build")) // .build),
        ready: (($attempt|gate("publication_ready")) // .ready),
        writer: ($attempt|gate("release")),
        attempt: $attempt.run_attempt,
        terminal: ($attempt.status=="completed")
    }) ];

def zero_proved($fact):
    . as $execution |
    .terminal and any($fact.proof[]; .attempt==$execution.attempt and
        (if .basis=="unreachable" then
            ($execution.writer==null or $execution.writer.conclusion=="skipped") and
            ((($execution.build|failed) and .job_id==$execution.build.id) or
             ($execution.ready.status=="completed" and ($execution.ready|passed|not) and
              .job_id==$execution.ready.id))
         else
            $fact.publication!="not_admitted" and
            (.basis|IN("all_skipped","pre_send","rejected")) and
            $execution.writer.status=="completed" and .job_id==$execution.writer.id and
            (any($execution.writer.steps[]; mutation and passed)|not) and
            (. as $proof | $execution.writer |
                if $proof.basis=="all_skipped" then skipped_mutations($proof.steps)
                else cited_steps($proof.steps) end)
         end));

def admitted_failure:
    (.build|passed) and (.ready|passed) and (.writer|failed) and
    any(.writer.steps[]; .name=="Admit publication" and passed);

# A verified completion can stand in for expired proof, but not contradict
# an authenticated validation entitlement. A failed validation can explain
# historical folding only before the first successful validation.
def contradicts_fold:
    .fact as $fact |
    executions as $attempts |
    ($attempts | map(.build|passed) | index(true)) as $first_validation |
    if $first_validation==null then false
    else
        any($attempts[:$first_validation][];
            .terminal and (.build|failed) and
            (.writer==null or .writer.conclusion=="skipped")) as $failed_before_validation |
        if $fact.publication=="blocked" then
            # A retry that reports verified inclusion can be blocked from
            # writing after the predecessor was already folded.
            $fact.covering_release==null or ($failed_before_validation|not)
        elif $failed_before_validation then false
        else
            any($attempts[]; .terminal and admitted_failure and
                (if $fact.publication=="failed_zero" then zero_proved($fact)
                 else any(.writer.steps[]; mutation and passed)|not end)) | not
        end
    end;

def state($fact):
    executions as $executions |
    any($executions[]; .build|passed) as $validated |
    if $fact==null then {outcome:"pending",reason:"missing_publication_evidence"}
    elif $fact.writes!="zero" then {outcome:"pending",reason:$fact.reason}
    elif $fact.publication=="blocked" and $validated then
        {outcome:"awaiting_publication",reason:$fact.reason}
    elif ($executions|length)>0 and all($executions[]; zero_proved($fact)) and
        (if $fact.publication=="failed_zero" then any($executions[]; admitted_failure)
         elif $fact.publication=="not_admitted" then
             ($validated|not) and any($executions[]; .build|failed)
         else false end)
    then {outcome:"fold"}
    elif $validated and $fact.publication=="not_admitted" then
        {outcome:"awaiting_publication",reason:$fact.reason}
    else {outcome:"pending",reason:"inconsistent_or_pending_attempt_evidence"}
    end;

def sha: type=="string" and test("^[0-9a-f]{40}\\z") and .!="0"*40;
def release: type=="object" and .=={tag,sha} and (.sha|sha) and
    (.tag|type=="string" and test("^v[0-9]+\\.[0-9]+\\.[0-9]+\\z"));
def fact($after):
    type=="object" and (.reason|type=="string" and length>0) and
    (.proof|type=="array") and
    (if has("covering_release") then (.covering_release|release) else true end) and
    (if .writes=="complete" then .publication=="completed" and .covering_release.sha==$after
     elif .writes=="zero" then (.publication|IN("not_admitted","blocked","failed_zero"))
     elif (.writes|IN("partial","uncertain")) then .publication=="unresolved"
     else .writes=="unknown" and .publication=="blocked"
     end);

def blocker($reason): {after,run_id:.run.id,reason:$reason};

def competing_blocker($pushes; $current_index):
    first($pushes | to_entries[] | select(.key!=$current_index) |
        .key as $index | .value |
        if (.fact.writes|IN("partial","uncertain")) then blocker(.fact.reason)
        elif (.run.attempts[-1] | .status!="completed" and (queued|not)) then
            blocker("active_retry")
        elif $index>$current_index and (.fact.writes==null or .fact.writes=="unknown") and
            any(.run.attempts[]; queued|not)
        then blocker(.fact.reason // "missing_publication_evidence")
        else empty end) // null;

def classify($facts):
    (.pushes | map(. + {fact:$facts[.after]})) as $pushes |
    .event as $event |
    (first($pushes | to_entries[] |
        select(.value.before==$event.before and .value.after==$event.after) | .key) // null) as $current_index |
    if $current_index==null then error("original push is missing") else . end |
    $pushes[$current_index] as $current |
    ($pushes[0:$current_index] | map(select(.fact.writes=="complete")) | last // null) as $prior |
    ($pushes[$current_index:] | map(select(.fact.writes=="complete")) | first // null) as $cover |
    (if $cover==null then null
     else $cover.fact.covering_release + ($current | {before,after,
        kind:(if .after==$cover.after then "completed" else "included" end)})
     end) as $disposition |
    if $current.fact.covering_release!=null and
        $current.fact.covering_release!=($disposition|{tag,sha})
    then error("covering release disagrees with first completion") else . end |
    (if $prior==null then 0 else ($pushes|map(.after)|index($prior.after))+1 end) as $start |
    if $disposition!=null then
        ($pushes|map(.after)|index($cover.after)) as $cover_index |
        if any($pushes[$start:$cover_index][];
            (.fact |
                (.writes|IN("partial","uncertain")) or
                (.covering_release!=null and .covering_release!=$cover.fact.covering_release)) or
            contradicts_fold)
        then error("predecessor evidence contradicts covering release") else . end |
        # Verified completion establishes which original Activity ranges were
        # folded. For exact replay, revalidate those ranges offline; subsequent
        # attempts and expired receipts cannot change their historical outcome.
        {predecessors:(if $disposition.kind=="completed" then
            [$pushes[$start:$current_index][] | {before,after,outcome:"fold"}]
         else [] end), $disposition, blocker:null}
    else
        competing_blocker($pushes; $current_index) as $global |
        [$pushes[$start:$current_index][] |
            . as $push | state(.fact) |
            if .outcome=="fold" and $global!=null then {outcome:"pending",reason:$global.reason} else . end |
            .reason as $reason |
            {predecessor:(($push|{before,after})+{outcome}),
             blocker:(if .outcome=="fold" then null else $push|blocker($reason) end)}
        ] as $rows |
        {predecessors:[$rows[].predecessor],$disposition,
         blocker:($global // first($rows[].blocker | select(.!=null)) //
            if $current.fact==null or $current.fact.writes=="unknown" then
                $current|blocker(.fact.reason // "missing_publication_evidence")
            else null end)}
    end;

if ($evidence|length)!=1 or ($facts|length)!=1 or ($facts[0]|type)!="object"
then error("expected one evidence and one facts object") else
    $evidence[0] |
    if all($facts[0]|to_entries[]; (.key|sha) and (.key as $after|.value|fact($after))) then
        classify($facts[0])
    else error("invalid publication fact") end
end
