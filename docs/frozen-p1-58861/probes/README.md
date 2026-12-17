# P1 探针规格索引（58861）

规格件，未接线：实现段移入 `corpus/tests/` 后按
`DESIGN-FROZEN-P1-58861.md` §7 跑冻结差分（cand-only=0 门）。

| 探针 | 期望 | 差分角色 | 转绿段 |
|---|---|---|---|
| p1_f1_freeze_basic_ok | pass | 新功能门 | S1+S2 |
| p1_f2_freeze_live_borrow | SLA-FROZEN-001，双点位 | 新功能门（反例） | S1 |
| p1_f3_frozen_write | SLA-FROZEN-002，双点位 | 新功能门（反例） | S2 |
| p1_f4_frozen_spawn_share | pass（精确值） | 新功能门 | S2 |
| p1_f5_freeze_source_consumed | UseAfterMove（既有） | 新功能门（反例） | S1 |
| p1_f6_frozen_into_mutable | TypeMismatch / SLA-FROZEN-002 | 新功能门（反例） | S2 |
| p1_f7_closure_capture_alias | SLA-FROZEN-001，双点位 | 新功能门（soundness） | S1 |
| p1_f8_container_element_borrow | SLA-FROZEN-001 / pass | 新功能门（soundness） | S1 |
| p1_x1_promote_freeze | pass / SLA-FROZEN-003 / ArenaEscape | 新功能门（组合） | S2 |

计数口径：失败集以「文件名 + ErrorKind/诊断码」为键对齐；
每条新违例须 `--error-format=json` 双点位行号实测对表（S4b 口径）。
F4 时序敏感项按 02_spawn_boundary 口径报通过率。
