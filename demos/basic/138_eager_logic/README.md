# 138 Short-Circuit Logic

对标 `tsgosa/demos/643_logic_short`（结果 `0,3`，两侧均不执行）。

- SLA `&&`/`||` 为短路求值（short-circuit）：`false && eff()` 与
  `true || eff()` 不执行右侧（exe 只打印 `0,3`、无 EFF 行，与 TS
  语义一致）。短路是已裁定语义（sala 24_sapy_blueprint
  (xviii)）；早期实现曾急求值（缺口 #21），已由 DEF-XVIII 修复，
  本 demo 随之同步口径（目录名保留历史命名）。

```bash
SA_PLUGIN_DEV=1 sa sla check demos/basic/138_eager_logic/main.sla
SA_PLUGIN_DEV=1 sa sla test demos/basic/138_eager_logic/main.sla
```
