# Identify an action before validating its tag so malformed references still count.
def action_id:
  if (.uses|type)=="string" then .uses|split("@")[0] else null end;

def require_action($id; $where):
  if .uses == null then
    error("\($where): missing \($id) step")
  elif action_id != $id then
    error("\($where): expected \($id), found \(.uses|tojson)")
  else
    (.uses|split("@")) as $parts |
    if ($parts|length)==2 and ($parts[1]|test("\\Av[0-9]+(?:\\.[0-9]+\\.[0-9]+)?\\z"))
    then . else error("\($where): \($id) has invalid tag in \(.uses|tojson)") end
  end;

def consistent_refs($where):
  map(select(has("uses")) |
    if (.uses|type)!="string" then error("\($where): invalid action reference \(.uses|tojson)")
    else select(.uses|startswith("./")|not) end) |
  group_by(action_id) |
  all(.[]; (.[0]|action_id) as $id |
    map(require_action($id; $where) | .uses) |
    if (unique|length)==1 then true
    else error("\($where): \($id) has inconsistent tags") end);
