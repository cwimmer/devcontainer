# Inputs are authenticated observations, not declarations from the publisher.
def passed: .status=="completed" and .conclusion=="success";
def failed: .status=="completed" and (.conclusion|IN("failure","cancelled"));
def skipped: .status=="completed" and .conclusion=="skipped";
def queued: (.status|IN("queued","requested","pending","waiting")) and
    all(.jobs[]; .status|IN("queued","requested","pending","waiting"));
def gate($name):
    [.jobs[]|select(.name==$name)] |
    if length<=1 then first // null else error("ambiguous job: \($name)") end;
def step($name): [.steps[]|select(.name==$name)] | if length==1 then .[0] else null end;
def phase($n): if $n==15 then "git-final" else "registry-\(if $n<10 then "0" else "" end)\($n)" end;
def pre_send($n):
    .phase==phase($n) and .request==null and
    (.reason|IN("failed_before_send","cancelled_before_send","authority","stale","collision",
        "blocked_predecessor","invalid_evidence")) and all(.verified[]; .ordinal<$n);
def writes:
    [.steps[]? | select(.name|test("^(registry-(0[1-9]|1[0-4])|git-final)\\z"))] | sort_by(.number);
def exact_steps:
    map(.name)==[range(1;16)|phase(.)];
def terminal_prefix:
    exact_steps and all(.[]; .status=="completed") and
    ([.[] | if passed then 0 elif skipped then 2 else 1 end] as $sequence |
        $sequence==($sequence|sort) and ([$sequence[]|select(.==1)]|length)<=1);
def ref: {id,digest};
def stop($reason): {writes:"unknown",publication:"blocked",$reason,proof:[]};
def unresolved($writes;$reason): {$writes,publication:"unresolved",$reason,proof:[]};
def proof($basis;$job;$steps;$artifact;$reason):
    {$basis,job_id:$job.id,steps:($steps|map(.number)),$artifact,$reason};
def admitted:
    (.build|passed) and (.ready|passed) and (.writer|step("Admit publication")|passed);
def observations($inventory):
    [$inventory.registry[] | {key:.ref,value:.digest}] +
    [$inventory.git.tags[] | select(.ref!=$inventory.marker) | {key:.ref,value:.oid}] | from_entries;
def executions($selection;$push):
    [$push.run.attempts[]|select(queued|not)] |
    [foreach .[] as $a ({}; {
        attempt:$a.run_attempt, terminal:($a.status=="completed"),
        build:(($a|gate("build")) // .build), ready:(($a|gate("publication_ready")) // .ready),
        writer:($a|gate("release")), build_attempt:(if ($a|gate("build"))!=null then $a.run_attempt else .build_attempt end),
        ready_attempt:(if ($a|gate("publication_ready"))!=null then $a.run_attempt else .ready_attempt end)
    }; . + (
        . as $x | ([$selection.bundles[],$selection.resumes[]]|map(select(.job_id==$x.writer.id))) as $archives |
        ($archives[0] // null) as $archive |
        {archive:$archive,owner:(if $archive==null then null
            elif $archive.data.proposal==null then $archive|ref else $archive.data.proposal end),
         receipt:([$selection.outcomes[]|select(.job_id==$x.writer.id)]|first // null),
         mutations:($x.writer|writes)}
    ))];
def evaluated($checked):
    . as $x | .receipt.data as $r | .mutations as $m |
    if .receipt!=null and ($r.readiness_job_id!=.ready.id or $r.readiness_attempt!=.ready_attempt or
        ($r.proposal!=.owner and ($r.proposal!=null or $r.phase!="preflight")) or
        (.archive!=null and $r.admission_sha256!=$checked[.archive.id|tostring].admission_sha256)) then
        {conflict:"contradictory_outcome_binding"}
    elif .archive!=null and (.archive.data.admission | .readiness_job_id!=$x.ready.id or
        .readiness_attempt!=$x.ready_attempt) then {conflict:"contradictory_archive_admission"}
    elif (.terminal|not) or (.writer!=null and .writer.status!="completed") then
        {conflict:"active_writer"}
    elif (.writer==null or (.writer|skipped)) and (.build|failed) then
        {proof:proof("unreachable";.build;[];null;"validation")}
    elif (.writer==null or (.writer|skipped)) and .ready.status=="completed" and (.ready|passed|not) then
        {blocked:true,proof:proof("unreachable";.ready;[];null;"readiness")}
    elif (.writer|skipped) and .archive==null and .receipt==null and (.ready|passed) then
        {blocked:true}
    elif .writer==null or (.writer|skipped) then
        {conflict:"missing_writer_evidence"}
    elif ($m|terminal_prefix|not) then
        {conflict:"incomplete_or_contradictory_mutation_steps"}
    elif all($m[]; skipped) then
        if $r!=null and ($r.request!=null or $r.verified!=[] or
            ($r.phase|IN("armed","preflight")|not) or
            ($r.reason|IN("definitive_rejection","possible_write","verified"))) then
            {conflict:"contradictory_outcome_for_skipped_mutations"}
        else
            (if (admitted and (.writer|failed)) and
                (($r.reason|IN("cancelled_before_send","failed_before_send")) or
                    ($r==null and (.writer|step("armed")|passed or skipped) and
                        all(.writer.steps[];.conclusion!="failure"))) then
                ($r.reason // (if .writer.conclusion=="cancelled" then "cancelled_before_send"
                               else "failed_before_send" end))
             else null end) as $reason |
            {blocked:($reason==null),fold:($reason!=null),proof:
                proof("all_skipped";.writer;$m;(.archive|if .==null then null else ref end);
                    ($reason // $r.reason // "not_admitted"))}
        end
    elif (admitted|not) or (.writer|step("armed")|passed|not) or .owner==null or
        (.writer|step("Admit publication")|.number)>=(.writer|step("armed")|.number) or
        (.writer|step("armed")|.number)>=$m[0].number or .archive.step_number>=(.writer|step("armed")|.number) then
        {conflict:"started_mutation_without_authenticated_owner"}
    else
        ([$m[]|select(skipped|not)]|length) as $started |
        ([$m[]|select(passed)]|length) as $verified |
        if $r!=null and
            (any($r.verified[]; .ordinal>$started) or
             ([$r.verified[].ordinal]!=[range(1;($r.verified|length)+1)]) or
             (.writer|step("Collect outcome")|.number)<=$m[-1].number or
             ($r.request!=null and ($r.request.ordinal!=$started or $r.phase!=phase($started) or
                ($r.request|.sends!=1 or .redirects!=0 or .retries!=0)))) then
            {conflict:"contradictory_outcome_for_started_mutation"}
        elif $started==1 and $verified==0 and (.writer|failed) and ($r.reason=="definitive_rejection" and
            $checked[.receipt.id|tostring].rejected) then
            {fold:true,proof:proof("rejected";.writer;[$m[0]];(.receipt|ref);$r.reason)}
        elif $started==1 and $verified==0 and (.writer|failed) and ($r|pre_send(1)) then
            ($r.reason|IN("failed_before_send","cancelled_before_send")) as $fold |
            {$fold,blocked:($fold|not),proof:proof("pre_send";.writer;[$m[0]];(.receipt|ref);$r.reason)}
        else
            # A failure before invoking the client cannot move this
            # destination. Keep earlier attempts' lower bounds intact.
            (if $verified<$started and ($r|pre_send($started)) then $started-1 else $started end) as $possible |
            {owner:.owner,started:$possible,verified:([$verified,(($r.verified // [])|map(.ordinal)|max // 0)]|max),
                job_id:.writer.id,artifact:(.archive|ref),
                outcome:(.receipt|if .==null then null else ref end),
                steps:($m[0:$started]|map(.number)),
                readback_end:(if any($r.verified[]?; .ordinal==15) then
                    (.writer|step("Collect outcome")|.completed_at) else null end),
                uncertain_aliases:(if $possible>3 and $possible<15 and $possible>$verified
                    and all($r.verified[]?; .ordinal!=$possible) then [$possible] else [] end)}
        end
    end | . + {attempt:$x.attempt};
def targets: .data.targets | .registry + [.git];
def unsettled_aliases($claims):
    [$claims[] as $earlier | $earlier.uncertain_aliases[] as $n |
        select(all($claims[];
            .attempt<=$earlier.attempt or .owner!=$earlier.owner or .verified<$n)) | $n] | unique;

def prefix($observed;$archive;$claims):
    ($claims|map(.started)|max) as $started |
    ($claims|map(.verified)|max) as $verified |
    ($archive|targets) as $targets |
    [$targets|to_entries[] | (.key+1) as $n | .value as $target |
        $observed[$target.ref] as $actual |
        (if $n<=$verified then [$target.desired]
         elif $n<=$started then [$target.prior,$target.desired] | unique
         else [$target.prior] end) as $permitted |
        {ref:$target.ref,$n,observed:$actual,$permitted,
         valid:($permitted|index($actual)!=null),changed:($actual==$target.desired and $target.prior!=$target.desired),
         desired:$target.desired}] as $rows |
    if any($rows[]; .valid|not) then
        {conflict:"destination_drift",targets:[$rows[] |
            select(.valid|not) | {ref,observed,expected:.permitted[0],permitted}]}
    else {
        matched: ([$rows[]|select(.n<=$started and .changed)]|length),
        git_attempted:($started==15),
        uncertain_alias: any(unsettled_aliases($claims)[]; . as $n | $rows[$n-1].observed!=$rows[$n-1].desired)
    } end;
def original_context($push;$run;$claims):
    [$run[] | . as $x | select(any($claims[];.attempt==$x.attempt and .started==15)) |
        .writer | step("git-final") | .started_at] as $starts |
    ($claims|map(.readback_end|select(.!=null))|min) as $end |
    if $end!=null and ($starts|length)>0 and all($starts[];.!=null) and ($starts|min)<=$end then
        {tag:$push.tag,sha:$push.sha,run_id:$push.run.id,start:($starts|min),$end}
    else null end;
# The first request freezes allocation even if its response is lost.
# These bounds describe request initiation, never remote application.
def claim_context($run;$claims):
    $claims[0] as $first |
    first($run[] | select(.attempt==$first.attempt)) as $execution |
    $execution.mutations[0] |
    {attempt:$first.attempt,job_id:$execution.writer.id,owner:$first.owner,
     start:.started_at,end:.completed_at};
# Each replacement must reproduce exactly the zero proofs available at
# freeze time, including failed attempts between the two original uploads.
def proposal_chain($run;$proof):
    reduce $run[] as $x ({latest:null,valid:true};
        if $x.archive==null then .
        elif $x.archive.data.proposal!=null then
            .valid = (.valid and $x.owner==(.latest|ref))
        else
            .latest as $prior | $x.archive.data as $new |
            [$proof[] | select(.attempt<$x.attempt)] as $past |
            .valid = (.valid and
                (if $prior==null then $new.superseded==null
                 else $new.admission.readiness_attempt>$prior.attempt and
                    $new.identity_sha256!=$prior.data.identity_sha256 and
                    [$past[].attempt]==[range(1;$x.attempt)] and
                    $new.superseded==($prior|{id,digest,attempt,proof:$past})
                 end)) |
            .latest=$x.archive
        end) | .valid;
# Completed Git plus the three live exact graphs is durable. When archives
# have expired, still reject incomplete or competing mutations in scope.
def bound_steps($kind;$producer):
    .writer as $job | .mutations[0].number as $first |
    ["Admit publication",$producer,"Upload "+$kind,"Bind "+$kind,"armed"] |
    map(. as $name | $job|step($name)) |
    all(.[]; passed) and (map(.number)==(map(.number)|unique|sort)) and .[-1].number<$first;

def historical_completion($run;$tag):
    [$run[] | select(.writer!=null and (.writer|skipped|not)) |
        . + {started:([.mutations[]|select(skipped|not)]|length)}] as $writers |
    [$writers[] | select(.started==15 and (.mutations[-1]|passed or .started_at!=null))] as $finals |
    if ($finals|length)!=1 or any($writers[];
        (.terminal|not) or (.writer.status!="completed") or (.mutations|terminal_prefix|not) or
        (.started>0 and ((admitted|not) or
           (bound_steps("release";"Freeze release")==bound_steps("resume";"Prepare resume")) or
           .attempt>$finals[0].attempt))) then stop("unexplained_git_completion")
    else {writes:"complete",publication:"completed",reason:"verified_history",proof:[],
          covering_release:($tag|{tag,sha})} end;

def resolve($inventory;$selection;$observed;$checked;$original;$local):
    . as $push | executions($selection;.) as $executions |
    [ $executions[] | select(
        # The original job may be waiting on readiness, or inside its
        # preflight. The pre-arm path separately verifies its exact upload.
        ($push.after==$original and .attempt==$push.run.run_attempt and
          (.terminal|not) and
          (.writer==null or (.writer.status=="in_progress" and .archive==null and
            all(.mutations[]; skipped or (.status!="completed" and .started_at==null)))))|not) |
        evaluated($checked) ] as $outcomes |
    [$outcomes[]|select(.owner!=null)] as $claims |
    [$outcomes[] | select(.proof!=null) | .proof + {attempt}] as $proof |
    ($inventory.completed[$push.after] // []) as $completed |
    if ($selection.historical // [] | index($push.after))!=null then
        if ($completed|length)!=1 then stop("unexplained_git_completion")
        else historical_completion(
            [$executions[] | select(.attempt!=$push.run.run_attempt or .terminal or $push.after!=$original)];
            $completed[0])
        end
    elif any($outcomes[];.conflict!=null) then stop(first($outcomes[].conflict|select(.!=null)))
    elif (proposal_chain($executions;$proof)|not) then stop("invalid_supersession")
    elif ($completed|length)>1 or (($claims|map(.owner)|unique)|length)>1 then stop("competing_proposals")
    elif $local!=null then
        ($completed[0] // null) as $tag |
        ([$selection.bundles[]|select((ref)==$claims[0].owner)]|first // null) as $archive |
        original_context($tag;$executions;$claims) as $hosted |
        if $completed!=[$local.tag] or $tag.before!=$push.before or
            $tag.run!=($push.run|{id:(.id|tostring),number:(.run_number|tostring)}) or
            $local.activity!=($push|{id:.activity_id,timestamp}) or
            unsettled_aliases($claims)!=[] or
            (($claims|length)>0 and ($archive.data.identity_sha256!=$local.identity_sha256 or
                $archive.data.targets.git.desired!=$tag.oid)) or
            ($hosted!=null and ($hosted.start>$local.original_context.end or
                $hosted.end<$local.original_context.start))
        then stop("inconsistent_local_completion")
        else
            {writes:"complete",publication:"completed",reason:"verified_local",$proof,$claims,
                git_attempted:true,covering_release:($tag|{tag,sha}),original_context:$local.original_context} +
            (if $archive==null then {} else
                {owner:($archive|ref),claim_context:claim_context($executions;$claims)} end)
        end
    elif ($completed|length)==1 then
        $completed[0] as $tag |
        ([$selection.bundles[]|select((ref) == $claims[0].owner)]|first // null) as $archive |
        if $tag.before!=$push.before or $tag.run!=($push.run|{id:(.id|tostring),number:(.run_number|tostring)}) or
            $archive==null or ($archive.data.targets.git.desired!=$tag.oid) or
            $archive.data.identity.digests!=$tag.digests or all($claims[];.started!=15) or
            (unsettled_aliases($claims)!=[]) then
            stop("unexplained_git_completion")
        else
            {writes:"complete",publication:"completed",reason:"verified",$proof,
                claim_context:claim_context($executions;$claims),
                owner:($archive|ref),git_attempted:true,covering_release:($tag|{tag,sha}),$claims} +
            (original_context($tag;$executions;$claims) |
                if .==null then {} else {original_context:.} end)
        end
    elif ($claims|length)>0 then
        ([$selection.bundles[]|select((ref)==$claims[0].owner)]|first // null) as $archive |
        prefix($observed;$archive;$claims) as $progress |
        if $progress.conflict!=null then stop($progress.conflict) + {targets:$progress.targets,$claims}
        elif $progress.uncertain_alias then
            unresolved("uncertain";"unsettled_alias") + {owner:$claims[0].owner,$claims}
        else unresolved((if $progress.matched>0 then "partial" else "uncertain" end);"possible_write") +
            {owner:$claims[0].owner,git_attempted:$progress.git_attempted,$claims,
             claim_context:claim_context($executions;$claims)}
        end
    else
        ($outcomes[-1] // {}) as $last |
        {writes:"zero",publication:(if $last.blocked then "blocked"
            elif $last.fold then "failed_zero" else "not_admitted" end),
            reason:($last.proof.reason // "preflight"),$proof}
    end;

def crosscheck($i;$s;$e;$observed):
    . as $facts |
    ([$i.completed[][]] | sort_by(.tag|ltrimstr("v")|split(".")|map([length,.]))) as $complete |
    ($e.discovery_start // $e.activation.before) as $start |
    (if $start==$e.activation.before then 0
     else ($complete|map(.sha)|index($start)) |
         if .==null then error("unverified discovery boundary") else .+1 end end) as $boundary |
    [ $facts|to_entries[].value | select(.writes|IN("partial","uncertain")) |
        .owner as $owner | $s.bundles[]|select((ref)==$owner) ] as $pending |
    [$s.bundles[] | select(.data.baseline.prior_release==null)] as $activation |
    ($activation[0].data.migration // []) as $migration |
    ([$migration[] | {key:.ref,value:.digest}] | from_entries) as $initial |
    (reduce $complete[] as $done ({expected:$initial,prior:null,consistent:true,
            snapshots:{initial:{prior:null,expected:$initial}}};
        . as $history |
        (first($s.bundles[] | select((ref)==$facts[$done.sha].owner)) // null) as $archive |
        .consistent = (.consistent and (if $archive==null then true else
            $archive.data.baseline.prior_release==.prior and
            all($archive|targets[]; . as $target | $history.expected[$target.ref]==$target.prior)
            end)) |
        .expected += $i.completed_targets[$done.tag] |
        .prior=($done|{tag,oid,sha}) |
        .snapshots[.prior.oid]={prior,expected}
    )) as $history |
    # Check frozen zero-write proposals at their own baseline. A later
    # verified release may now occupy those exact names and advance aliases.
    [$s.bundles[] | select(.data.event.after as $sha | $facts[$sha].owner!=ref)] as $zero |
    [$zero[] | .data.baseline.prior_release as $prior |
        $history.snapshots[$prior.oid // "initial"] as $snapshot |
        select($snapshot==null or $snapshot.prior!=$prior or
            any(targets[]; . as $target | $snapshot.expected[$target.ref]!=$target.prior))] as $inconsistent |
    $history.expected as $expected |
    (if ($pending|length)==1 then ($pending[0]|targets|map(.ref)) else [] end) as $moving |
    ([($expected|keys[]), ($observed|keys[])]|unique) as $refs |
    [$refs[] | . as $ref | select(($moving|index($ref))==null and
        ($ref|test(":(v[0-9]+(\\.[0-9]+){0,2}|latest|opencode2?)\\z|^refs/tags/v[0-9]+(\\.[0-9]+){2}\\z")) and
        (($initial=={} and $complete==[] and ($ref|test(":(latest|opencode|opencode2)$")))|not) and
        $expected[$ref]!=$observed[$ref])] as $drift |
    if any($facts[];.writes=="unknown") then .
    elif ($pending|length)>1 then
        map_values(if .writes|IN("partial","uncertain") then stop("competing_proposals") else . end)
    elif any($complete[$boundary:][].sha; $facts[.].writes!="complete") then
        .[$e.event.after]=stop("unverified_release_history")
    elif ($complete|length)>0 and ($complete[0]|{before,after:.sha})!=$e.activation then
        .[$e.event.after]=stop("missing_activation_completion")
    elif $history.consistent==false then
        .[$e.event.after]=stop("contradictory_completed_history")
    elif $inconsistent!=[] then
        .[$inconsistent[0].data.event.after]=stop("frozen_baseline_drift")
    elif $drift!=[] then
        (first($zero[] | select(any(targets[]; .ref as $ref | $drift|index($ref)!=null)) |
            .data.event.after) // $e.event.after) as $sha |
        .[$sha]=stop("unexplained_destination_drift") + {
            targets:[$drift[] as $ref | {$ref,expected:$expected[$ref],observed:$observed[$ref]}]}
    elif ($pending|length)==1 and ($pending[0].data.baseline.prior_release!=$history.prior or
        any($pending[0]|targets[]; . as $target | $expected[$target.ref]!=$target.prior)) then
        .[$pending[0].data.event.after]=stop("frozen_baseline_drift")
    else . end;

$evidence[0] as $e | $inventory[0] as $i | $selection[0] as $s | $checked[0] as $c |
observations($i) as $observed |
def direct: [.[] | select(.ref|test("^refs/tags/v(0|[1-9][0-9]*)(\\.(0|[1-9][0-9]*)){2}\\z")) |
    {ref,oid}] | sort_by(.ref);
if $e.head!=$i.git.head or ($i.git.tags|direct)!=($e.tags|direct) then
    error("Git inventory disagrees with collected evidence")
else
    [$e.pushes[] | {key:.after,value:resolve($i;$s;$observed;$c;$e.event.after;
        if .after==$e.event.after then $local_completion[0] else null end)}] |
    from_entries | crosscheck($i;$s;$e;$observed) |
    reduce $e.pushes[] as $push (.; .[$push.after].run_id=($push.run.id|tostring))
end
