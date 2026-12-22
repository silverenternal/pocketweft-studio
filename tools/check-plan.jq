# Run with jq -e -f tools/check-plan.jq todo.json
def ensure(ok; message): if ok then . else error(message) end;
def present: type == "string" and test("\\S");
def unique_ids: map(.id) | length == (unique | length);
def refs($allowed): type == "array" and length > 0 and length == (unique | length) and (. - $allowed == []);
def ordered($done):
  if length == 0 then $done
  else
    [ .[] | select((.depends_on - $done | length) == 0) | .id ] as $next
    | if ($next|length) == 0 then error("循环依赖或受影响的任务 " + (map(.id) | join(", ")))
      else map(select(.id as $id | $next | index($id) == null)) | ordered($done + $next)
      end
  end;
. as $plan
| ensure(.architecture.backend.language == "Rust"; "后端语言应为 Rust")
| ensure(.architecture.harness.cycle | type == "array" and length > 0 and all(.[]; present); "缺少任务执行流程")
| ensure(.evaluation.levels | type == "array" and unique_ids and
    ((["L0","L1","L2","L3","L4"] - map(.id)) == []) and
    all(.[]; all([.id,.name,.definition][]; present)); "评测层级缺失、重复或未定义")
| ensure(.evaluation.cases | type == "array" and unique_ids and
    ((["single","continue","compare","recover","handoff","paired_fork","coverage"] - map(.id)) == []) and
    all(.[]; all([.id,.goal,.check][]; present)); "评测样例缺失、重复或缺少验收条件")
| ensure(.evaluation.protocol | type == "array" and length > 0 and all(.[]; present); "缺少对照方案")
| ensure(.milestones | type == "array" and length > 0 and unique_ids; "里程碑为空或编号重复")
| ensure(.tasks | type == "array" and length > 0 and unique_ids; "任务为空或编号重复")
| [.milestones[].id] as $versions
| [.tasks[].id] as $ids
| .architecture.harness.state_contract as $state
| ensure(all([$state.modes.view,$state.modes.restart,$state.modes.resume,$state.proof,$state.fallback][]; present); "状态恢复边界或证据要求缺失")
| .evaluation.comparison as $comparison
| ensure($comparison.baselines | type == "array" and unique_ids and
    ((["native","script","retrieval","dedup","uniform"] - map(.id)) == []) and
    all(.[]; all([.id,.name,.scope][]; present)); "强对照缺失、重复或定义不完整")
| [$comparison.baselines[].id] as $controls
| ensure(all(["assessment_slots","model_calls","gpu_seconds","elapsed_seconds","human_minutes","total_cost"][];
    . as $key | $comparison.budgets[$key] | present); "资源口径不完整")
| ensure($comparison.rules | type == "array" and length > 0 and all(.[]; present); "缺少优势判定规则")
| ensure($comparison.claims | type == "array" and unique_ids and
    ((["task","selection","coverage","efficiency"] - map(.id)) == []) and
    all(.[]; (.id | present) and (.metric | present) and (.controls | refs($controls)) and (.tasks | refs($ids)));
    "判定项缺失、重复或引用了未知任务或对照")
| [.tasks[] | select(.status == "done") | .id] as $done
| [ .tasks[]
    | . as $t
    | ensure(all([.id,.title,.scope,.deliverable,.acceptance,.milestone,.owner,.priority,.status][]; present); "任务字段不全 \(.id)")
    | ensure(($versions | index($t.milestone)) != null; "里程碑不存在 \(.id)")
    | ensure($plan.workflow.teams[$t.owner] and $plan.workflow.priorities[$t.priority]; "负责人或优先级错误 \(.id)")
    | ensure(($plan.workflow.statuses | index($t.status)) != null; "状态错误 \(.id)")
    | ensure(.depends_on | type == "array" and length == (unique | length) and (. - $ids == []); "重复或未知依赖 \(.id)")
    | ensure(all($plan.tasks[]; .id as $p | ($t.depends_on|index($p)) == null or
             (.milestone as $v | ($versions|index($v)) <= ($versions|index($t.milestone)))); "依赖了后续版本 \(.id)")
    | ensure(.evidence | type == "array" and all(.[];present); "证据格式错误 \(.id)")
    | ensure(.status != "done" or ((.evidence|length)>0 and .depends_on - $done == []); "完成证据或前置任务缺失 \(.id)")
    | ensure(if .status == "blocked" then (.blocker|present) else .blocker == null end; "阻塞信息不符 \(.id)")
  ] as $tasks
| ($tasks | ordered([])) as $order
| [ .milestones[] | .id as $v
    | ensure((.id|present) and (.goal|present) and (.estimate|present) and (.release_gate|type=="array" and length>0 and all(.[];present)); "验收条件不全 \(.id)")
    | {version:$v, tasks:([$tasks[]|select(.milestone==$v)]|length)}
    | ensure(.tasks>0; "空里程碑 \(.version)")
  ] as $counts
| {project, milestones:$counts, total:($order|length), done:($done|length),
   ready:[$tasks[] | select(.status=="todo" and .depends_on - $done == [])|.id]}
