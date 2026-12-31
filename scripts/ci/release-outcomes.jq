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

# Reconciliation can independently bracket creation by verified absence and
# matching readback. Bind those observations to this exact completed release.
def utc:
    type=="string" and (. as $raw | try (fromdateiso8601|todateiso8601==$raw) catch false);

def check_context:
    .fact.original_context as $context |
    if (.fact // {} | has("original_context") | not) or
       (.fact.writes=="complete" and ($context|{tag,sha})==.fact.covering_release and
        $context.run_id==(.run.id|tostring) and
        ($context.start|utc) and ($context.end|utc) and $context.start<=$context.end)
    then . else error("invalid original completion context") end;

# The tagger date is the push's Activity timestamp. A failed Git send may
# have landed, and a read-only retry will never acknowledge that send.
def completion_window:
    .fact.original_context as $context |
    [.run.attempts[] | gate("release") | select(.!=null) | .started_at as $job_start |
        .steps[] | select(.name=="git-final" and .conclusion!="skipped" and
            (.started_at!=null or .status=="completed")) | . + {$job_start}] as $finals |
    ([$finals[] | select(passed and .completed_at!=null) | .completed_at] | min) as $end |
    [$finals[] | select(.job_start==null or .job_start<=$end)] as $possible |
    if $end==null and $context!=null then $context | {start,end}
    elif $end==null or any($possible[]; .started_at==null) then
        error("covering Git creation time is not established")
    else {start:($possible | map(.started_at) | min),$end} |
        if $context!=null and ($context.start>.end or $context.end<.start)
        then error("conflicting Git creation windows") else . end
    end;

def claim_window:
    .fact.claim_context as $claim |
    [.run.attempts[] | select(.run_attempt==$claim.attempt) | gate("release") |
        select(.id==$claim.job_id and .status=="completed") | .steps[] |
        select(.name=="registry-01" and .status=="completed" and .conclusion!="skipped")] as $steps |
    if $claim.owner==null or $claim.owner!=.fact.owner or ($steps|length)!=1 or
        ($claim.start|utc|not) or ($claim.end|utc|not) or $claim.start>$claim.end or
        $steps[0].started_at!=$claim.start or $steps[0].completed_at!=$claim.end
    then error("first release request time is not established")
    else $claim|{start,end} end;

def historical_attempts($window):
    [.run.attempts[] | select(queued|not) |
        . as $attempt |
        [.jobs[] | select(.conclusion!="skipped" and
            (.started_at!=null or (.status|IN("completed","in_progress"))))] as $executed |
        if ($executed|length)==0 or any($executed[]; .started_at==null) then
            error("predecessor attempt start is not established")
        elif all($executed[]; .started_at>$window.end) then
            {side:"after"}
        elif .status=="completed" and
            all($executed[]; .completed_at!=null and .completed_at<$window.start) then
            {side:"before",$attempt}
        else error("predecessor attempt overlaps covering Git creation") end
    ] as $timeline |
    ($timeline|map(.side=="after")) as $order |
    if $order!=($order|sort) then
        error("predecessor attempt order contradicts job times")
    else [$timeline[] | select(.side=="before") | .attempt] end;

def historical_publisher_failure($fact; $later_retry):
    admitted_failure and zero_proved($fact) and
    (if $fact.publication=="failed_zero" and ($later_retry|not) then true
     else
        . as $execution |
        # The aggregate may now report inclusion. Only this attempt's
        # confirmed termination (or a cancellation before arming) qualifies.
        ((.writer.conclusion=="cancelled") and
            all($fact.proof[]; .attempt!=$execution.attempt or .reason==null) and
            any(.writer.steps[]; .name=="armed" and .conclusion=="skipped")) or
        any($fact.proof[]; . as $proof |
            .attempt==$execution.attempt and .job_id==$execution.writer.id and
            (.reason|IN("cancelled_before_send","failed_before_send","definitive_rejection")) and
            ($execution|zero_proved($fact + {proof:[$proof]})))
     end);

def historical_fold($window):
    .fact as $fact |
    historical_attempts($window) as $past |
    (([.run.attempts[] | select(queued|not)]|length)>($past|length)) as $later_retry |
    .run.attempts=$past |
    executions as $attempts |
    ($attempts | map(select(.build|passed)|.build.id) | last // null) as $validation |
    if $validation==null then
        any($attempts[]; .terminal and (.build|failed)) and
        all($attempts[]; .writer==null or .writer.conclusion=="skipped")
    elif $fact.publication=="blocked" and ($later_retry|not) then false
    else
        all($attempts[]; .writer==null or .writer.conclusion=="skipped" or zero_proved($fact)) and
        ($attempts[-1] | .build.id==$validation and historical_publisher_failure($fact; $later_retry))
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
    (.pushes | map(. + {fact:$facts[.after]} | check_context)) as $pushes |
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
        $pushes[$start:$cover_index] as $covered |
        if ($covered|length)>0 then
            ($cover|completion_window) as $completion |
            (if $cover.fact|has("claim_context") then $cover|claim_window else $completion end) as $window |
            if $window.end>$completion.end then error("claim follows completion") else . end |
            # A blocked retry may fall between the first request and Git.
            # It must still be strictly outside both authenticated windows.
            if any($covered[];
                historical_attempts($completion) as $at_completion |
                (.fact | (.writes|IN("partial","uncertain")) or
                    (.covering_release!=null and .covering_release!=$cover.fact.covering_release)) or
                ($at_completion|length)==0 or
                (historical_fold($window)|not))
            then error("predecessor evidence contradicts covering release") else . end
        else . end |
        # Verified completion establishes which original Activity ranges were
        # folded. For exact replay, revalidate those ranges offline; subsequent
        # attempts and expired receipts cannot change their historical outcome.
        {predecessors:(if $disposition.kind=="completed" then
            [$pushes[$start:$current_index][] | {before,after,outcome:"fold"}]
         else [] end), $disposition, blocker:null}
    else
        competing_blocker($pushes; $current_index) as $global |
        (if $global==null and $start<$current_index and ($current.fact.writes|IN("partial","uncertain"))
         then $current|claim_window else null end) as $window |
        [$pushes[$start:$current_index][] |
            . as $push |
            if $window==null then state(.fact)
            elif .fact.writes=="zero" and historical_fold($window) then {outcome:"fold"}
            else error("predecessor evidence contradicts first release request") end |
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
