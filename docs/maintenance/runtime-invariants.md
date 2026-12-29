# 引擎与运行时跨层不变量

汇总跨越 App、Bridge、引擎补丁或容器层的持久运行时不变量；改动对应模块前需同时检查两端契约。

## 1. 定时任务确认边界（助手工具 vs 界面 Remote）

- **规则**（与官方 DSH `0.2.2-rc.1` 一致）：
  - **有 `actor`（助手工具 `schedule_create` / 修改）**：必须先经用户确认完整任务再进入串行提交（等待确认期间不持有写队列）；拒绝、取消、超时、服务停止或无确认界面均不保存；批准仅覆盖本次变更；子代理在 `runForCaller` 拒绝。
  - **无 `actor`（用户界面经 Remote `schedule.create` / `edit` / `run`）**：不弹确认，直接提交；与助手路径共用删除准入、目标、未来时间与 `expectedUpdatedAt` 冲突校验。
- **原因**：网页凭据明文位于 `~/.dsh/.credentials.yaml`，能直接调 Remote 的本机进程同样能经 `$events/result` 应答确认，对无 actor 路径加确认既挡不住凭据持有者，还会破坏官方页面直连保存。
- **验证**：`DSH_PREFIX=<prefix> node --test runtime/tests/schedule-authorization.test.mjs`、`runtime/tests/schedule-remote-origin-live.mjs`、`runtime/tests/schedule-tool-web-live.mjs`。

## 2. tawcroot 手机存储绑定边界（`runtime/tawcroot/bind-aware-oracle.diff`）

- **触发条件**：已授权手机存储绑定至 `/sdcard`，`/root/手机存储` 为指向它的符号链接，而 rootfs 内同名 `/sdcard` 残留不可搜索占位目录（如 PRoot 异常退出遗留的 mode `000` glue 目录）时，原 `prod_readlink` 预解链会返回 `EACCES`。
- **不变量**：`prod_readlink` 遇到已激活的绑定目标或其子路径时停止查询 rootfs shadow，沿既有 ENOENT 停步分支保留 suffix，交由最终绑定路由选 fd 并执行只读检查；不新增绑定、不改变 `NOFOLLOW/lstat/readlink` 与权限语义。
- **构建与验证**：更新上游 tawc pin 时须复核所有旧块唯一性，manifest `sourcePatches` 按序记录本地 diff 路径与 SHA256。
  - `python3 -m unittest discover -s runtime/tests -p test_tawcroot_build.py`
  - `python3 runtime/tawcroot/build.py --archive <pinned-tawc.zip> --offline --ndk <ndk-path>`
