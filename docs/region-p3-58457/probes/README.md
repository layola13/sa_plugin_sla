# P3 探针规格索引（58457）

规格件，未接线：实现段移入 `corpus/tests/` 后按
`DESIGN-REGION-P3-58457.md` §5 跑冻结差分（cand-only=0 门）。

| 探针 | 期望 | 差分角色 |
|---|---|---|
| p3_r1_region_ok_basic | pass | 新功能门 |
| p3_r2_region_byvalue_param | SLA-REGION-002 | 新功能门（反例） |
| p3_r3_region_local_tie | SLA-REGION-003，双点位 | 新功能门（反例） |
| p3_r4_region_projection | ok_deref pass / bad_plain SLA-REGION-003 | 新功能门 |
| p3_r5_region_callsite_escape | SLA-REGION-004，双点位 | 新功能门（反例） |
| p3_r6_region_static | ok_static pass / bad_static SLA-REGION-006 | 新功能门 |
| p3_r7_region_no_clause_compat | pass（base 同） | cand-only=0 门 |
| p3_r8_region_multi_shortest | SLA-REGION-004 | 新功能门（反例） |
| p3_p1_promote_ok | pass | 新功能门 |
| p3_p2_promote_banned_closure | SLA-REGION-102，双点位 | 新功能门（反例） |
| p3_p3_promote_borrow_source | SLA-REGION-103 | 新功能门（反例） |
| p3_p4_promote_nested_two_levels | pass | 新功能门 |
| p3_p5_promote_source_consumed | UseAfterMove（既有） | 新功能门（反例） |
| p3_p6_promote_outside_arena | SLA-REGION-101 | 新功能门（反例） |
| p3_g1_scope_spawn_join_ok | P2 后 pass；P2 前 ArenaGoroutine | 待启用（P2） |
| p3_g2_scope_handle_escape | ArenaGoroutine，双点位 | 待启用（P2） |
| p3_g3_scope_join_outside | ArenaGoroutine，双点位 | 待启用（P2） |
| p3_g4_chan_escape | ArenaGoroutine | 待启用 + cand-only=0 门 |
| p3_x1_promote_freeze_placeholder | P1 后 pass | 待启用（P1） |
| p3_x2_contract_after_promote | pass | 新功能门（组合） |

计数口径：失败集以「文件名 + ErrorKind/诊断码」为键对齐；
每条新违例须 `--error-format=json` 双点位行号实测对表（S4b 口径）。
