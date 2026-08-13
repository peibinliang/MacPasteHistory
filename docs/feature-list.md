# 粘易功能清单 / Feature List

本清单描述当前 `release/v1.1` 分支已经接入的生产行为及其边界。它不是发布通过声明；仍未执行的真实 GUI、辅助功能、外部应用和升级验收记录在 [手工 QA 记录](release/manual-qa-record.md) 与 [PD-015](planning/PENDING_DECISIONS.md)。

This list describes production behavior currently wired on `release/v1.1`. It is not a release-readiness claim; direct GUI, Accessibility, external-app, and upgrade evidence remains open in the [manual QA record](release/manual-qa-record.md) and [PD-015](planning/PENDING_DECISIONS.md).

## Pinned Slots / 固定槽位

- Exactly nine persistent slots, numbered 1–9; an empty slot has no database row. / 固定提供 1–9 共九个持久槽位；空槽位不保存数据库行。
- A slot stores an independent History text snapshot, a slot-owned History image copy, or trimmed non-blank custom text of at most 100,000 user-perceived characters. / 槽位可保存历史文本快照、槽位自有的历史图片副本，或最多 100,000 个用户可感知字符的非空自定义文本。
- Assigning to an occupied slot—including custom-text editing—requires confirmation and a matching revision; cancel or stale state preserves the old snapshot. / 向已占用槽位赋值（包括编辑自定义文本）必须确认并匹配 revision；取消或并发状态过期不会覆盖原快照。
- **Copy Slot** needs no Accessibility permission. **Paste Slot** uses the shared opt-in Automatic Paste policy and retains clipboard content for manual `Command-V` when unavailable. / “复制槽位”无需辅助功能权限；“粘贴槽位”沿用显式开启的自动粘贴策略，无法自动粘贴时保留剪贴板内容供手动 `Command-V`。
- Ordinary History deletion and cleanup never own slot records or slot assets. Confirmed **Clear All Data** removes them. / 普通历史删除与清理不拥有槽位记录或资产；确认“清除全部数据”会删除它们。

## Tags / 标签

- **Manage Tags** is available from the More Actions menu and detail view of text and image History. It creates or reuses, attaches, detaches, renames, and confirm-deletes reusable Tags. / 文本和图片历史的更多操作菜单及详情页均提供“管理标签”，支持创建或复用、关联、移除、重命名和确认删除。
- Tag names are trimmed, control-character-free Unicode strings of 1–32 user-perceived characters. Canonically/compatibly equivalent and locale-independently case-folded forms share one identity. / 标签名去除首尾空白后须为 1–32 个用户可感知字符且不能含控制字符；Unicode 规范/兼容等价及 locale-independent case folding 后相同的名称共用一个身份。
- Each History item accepts at most 20 distinct Tags. Deleting a Tag removes its associations but never its History payloads. / 每条历史最多关联 20 个不同标签；删除标签只移除标签及关联，不删除历史 payload。
- `tag:Work` and quoted values such as `tag:"Design System"` use the public structured-search parser. Distinct repeated Tags use AND semantics; invalid Tag tokens stay removable and never broaden the result. / `tag:Work` 与 `tag:"Design System"` 等带引号写法使用公共结构化搜索解析器；多个不同标签按 AND 组合，无效标签 token 可移除且不会放宽结果。
- Tags never protect History from retention, count, storage cleanup, or explicit deletion. / 标签不会阻止历史被保留期、数量、存储清理或显式删除规则移除。

## Smart Collections / 智能集合

- The main-panel bar supports create, open, edit, move up/down, and confirmed delete. Names are unique normalized strings of 1–64 characters; original queries are 1–512 characters; at most 100 definitions exist. / 主面板栏支持新建、打开、编辑、上下移动和确认删除；名称经规范化后唯一且长度为 1–64，原始查询长度为 1–512，最多保存 100 个定义。
- Collections store a query, version, and stable order—not History IDs, membership rows, or payload copies. Opening or refreshing executes the shared parser, filter, candidate-provider, and ranking pipeline again. / 集合只保存查询、版本和稳定顺序，不保存历史 ID、成员行或 payload 副本；每次打开或刷新都会重新执行共享的解析、筛选、候选与排序管线。
- Newly matching History appears dynamically and deleted/non-matching History disappears. A valid query referencing a deleted Tag returns zero matches. / 新符合条件的历史会动态出现，已删除或不再匹配的历史会消失；有效查询引用已删除标签时返回零结果。
- Malformed stored queries, unsupported query versions, and candidate-provider failures fail closed with no History while preserving the definition for edit or retry. / 已保存查询损坏、查询版本不受支持或候选 provider 失败时均 fail closed，不显示历史，同时保留定义供编辑或重试。

## Local Data Boundary / 本地数据边界

Tags, associations, and Smart Collection definitions remain in local Application Support SQLite and add no network request or new system permission. Confirmed **Clear All Data** deletes Collections, associations, Tags, and History atomically before best-effort payload-file cleanup; Pinned Slot cleanup follows its separate owned-asset boundary.

标签、关联与智能集合定义仅保存在本机 Application Support SQLite 中，不新增网络请求或系统权限。确认“清除全部数据”会先在事务中删除集合、关联、标签和历史，再尽力清理 payload 文件；固定槽位按独立的自有资产边界清理。
