# 管理端计划 C：代小程序发布全流程 Implementation Plan

> 日期：2026-08-16 · 状态：**已实施**
> 对应设计：`../specs/2026-08-15-admin-console-design.md` §2、§6、§8、§9.3、§10、§13
> 覆盖交付批次：设计 §14 的**第 5、6、7 批** + 计划 B 未做的两个平台端点
> 前置：计划 A（服务端初始化与只读接口）、计划 B（前端骨架与只读工作台）均已完成

**Goal:** 让代小程序发版脱离微信开发者工具与 `admin-cli`：从代码模板库取模板 → 上传体验版 →
提审 → 收审核回调 → 发布 → 必要时回退，全在管理端界面里走完。同时补齐设计 §10 里
计划 A 未实现的 `platform/auth-url` 与 `platform/reconcile`。

**Architecture:** 服务端新增 `internal/mpdev`（业务层，收窄接口注入微信客户端与仓储）+
`internal/mpversion`（`mp_version` 表）+ `internal/reconcile`（对账逻辑从 `admin-cli` 抽出，
两处共用）。微信接口按令牌归属分两族放进 `pkg/wxopen/wxatemplate.go`（服务商级）与
`wxadev.go`（授权方级）。代码审核结果是**授权方回调**（`MsgType=event` + `Event`），
管线因此从「只按 InfoType 路由」扩展成两个命名空间。前端在计划 B 的骨架上加六个页面，
三槽位的可用操作矩阵抽成 `lib/mpslots.ts` 的纯函数以便单测。

**Tech Stack:** 服务端同计划 A；前端同计划 B。

## Global Constraints

沿用计划 A / B 的全部约束，外加这几条本轮特有的：

- **微信调用成功之后才落库**。反过来会在微信失败时留下一条根本不存在的"体验版"，
  而界面把本地那一行当真相源展示。
- **微信上游错误原文不外传**，只有 `*wxopen.APIError`（仅含 errcode + errmsg）才回传前端 ——
  但这一类**必须**带 errcode 出去：没有它，"提审失败"四个字在微信几十种拒绝理由面前毫无用处。
- **审核状态不轮询**。`weapp_audit_success` / `weapp_audit_fail` 是推送事件，收到即更新。
- **三槽位并行**：任何"上一步没做完就不让做下一步"的判断都是错的。
- 前端：三槽位的操作矩阵**不许散进 JSX**，收在纯函数里并单测（设计 §13）。

---

## 已完成的任务

### 服务端

- [x] **C1 `pkg/wxopen` 代小程序 API 层**
      `wxatemplate.go`：草稿箱、加入模板库、模板列表、删除模板（4 个，用
      `component_access_token` 但查询键名是 `access_token`——与 `/cgi-bin/component/*`
      那族相反，传错只会得到 41001/40001）。
      `wxadev.go`：commit、二维码、提审、撤回、查审核、发布、历史版本、回退、
      域名读写、隐私协议读写、手机号、加密密钥（14 个）。
      `Client.GetRaw`：二维码返回图片二进制，失败时微信仍回 JSON errcode，先探再当图片用。
      12 个协议细节单测（查询键名、`template_id` 必须是字符串、`ext_json` 必须是字符串、
      `item_list` 留空不能变成显式空值、`modify_domain` 四个字段不能 omitempty…）。

- [x] **C2 `mp_version` 表 + `internal/mpversion`**
      DDL 追加进 `sqls/develop/develop.sql`。索引用 `created_at` 而非设计稿写的 `id`
      （Redis INCR 不保证单调，工作区规范禁止用 id 表达时间序）。
      **刻意不加 `(appid, user_version)` 唯一键**：微信允许同版本号反复 commit 覆盖体验版。

- [x] **C3 回调支持 Event 路由 + 三个审核处理器**
      `Message` 加 `Event` 与四个审核字段；`routingKey()` 两个命名空间（`InfoType` /
      `event:<Event>`）；`RegisterEvent`；`Replay` 带 `authorizerAppID`。
      幂等键为授权方事件**单开 `wevt:` 分支**，让已有三类事件的键逐字节不变
      （`uk_callback_idem` 是永久唯一索引，改格式等于让历史键全部失效）。
      授权方事件的 appid 由管线从 URL 补进 `Message` —— 报文体里根本没有它。

- [x] **C4 `internal/mpdev` 业务层**
      三槽位、commit、提审、撤回（退回 `committed` + 保留 `audit_id`，不引入第七个 stage）、
      发布（先让位旧线上版再置新版）、回退（本地无记录时补占位行）、与微信校准、
      域名、隐私（`SetPrivacy` 先读再写，避免全量覆盖误删 `setting_list`）、模板库。
      27 个单测，含微信审核状态码映射（**0 是成功不是未开始**）。

- [x] **C5 管理端与内网新端点**
      `/api/admin/v1`：小程序 15 个 + 模板库 4 个 + `platform/auth-url` 与 `platform/reconcile`。
      `/inner/mp/user-phone`、`/inner/mp/user-encrypt-key`（§1.4.14/1.4.15 —— 调用方是
      下游业务服务而不是人，所以放 `/inner` 不放管理端）。
      对账逻辑抽进 `internal/reconcile`，`admin-cli sync-authorizers` 改为薄包装，
      既有测试一行未改。

### 前端

- [x] **C6 版本与发布 / 审核记录 / 域名与隐私**
      三槽位卡片 + 上传/提审/撤回/发布/回退/校准；体验版二维码套白色卡片（设计 §7 深色补偿）；
      驳回原因与截图 media_id 就地显示；域名区分「已配置 / 已生效」；
      隐私页只改联系方式并写明为什么不动 `setting_list`。

- [x] **C7 代码模板库 / 授权新账号 / 对账**
      模板库删除带就地二次确认；授权链接写明预授权码 10 分钟失效；
      对账三组结论分开成块（其中两组语义相反，绝不合并）。

- [x] **C8 文档**
      `code-map/server.md`、`code-map/admin.md`、`capability-inventory.md` §1.4、
      子仓 `CLAUDE.md` 与 `README.md`。

---

## 本轮的取舍与偏离

| 事项 | 决定 | 理由 |
|------|------|------|
| 草稿箱/模板列表用 GET 而非能力清单记的 POST | 按微信现行文档用 GET | 清单那一列记的是老 Java SDK 的调用方式；真机验证后若不通，改这两处的 HTTP 方法即可 |
| 撤回审核没有独立 stage | `committed` + `audit_id ≠ 0` | 设计 §9.3 把 stage 枚举定死为六个；这个组合已足够区分，且不需要数据迁移 |
| 增加 `weapp_audit_delay` 处理器 | 做了（设计只要求两个） | 不注册它，每次延后推送都在日志里留一条「未注册的回调类型」，久了会淹没真正有用的告警 |
| 增加 `GET /slots` 与 `GET /history-versions` | 做了（设计 §10 未列） | 三槽位与回退目标都是**只读**数据；不给它们独立端点，前端只能靠有副作用的 `/sync` 拿 |
| 线上版不自动校准 | 只校准审核槽位 | 微信没有「当前线上版本是什么」的查询接口，`get_history_version` 返回的是可回退版本 |
| 二维码失败时回信封 | 是（成功仍是 📡 二进制） | 一次失败在 `<img>` 里只是一张破图，什么线索都没有 |
| 提审的 `item_list` | 高级输入框，透传 JSON | 微信改过多次结构，在本层复刻一遍只会成为下次改版的负担；留空是正常用法 |

## 未做（记录在案）

- **S4 授权方业务消息转发下游**。回调流水页仍只读。
- **代公众号运营**（§1.5）。公众号账号区仍是两页。
- 驳回截图只给 `media_id`：本服务没有代下载素材的能力，要看图得去微信后台。
- E2E 测试（设计 §2 明确不做）。
