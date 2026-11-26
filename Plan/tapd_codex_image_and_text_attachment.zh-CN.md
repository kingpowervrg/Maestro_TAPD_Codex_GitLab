# TAPD 图片与文本附件接入 Codex 的实施方案

状态为待实现。这个方案的实现目标是读取 TAPD 详情和评论中的文字、图片、MP4 和 GIF，并把它们传递给 Codex，让 Codex 直接感知缺陷描述。验收样本固定为缺陷 `1154044737001819900`：[【战报】未启用战阵时，战报界面会默认显示原始战阵](https://www.tapd.cn/tapd_fe/54044737/bug/detail/1154044737001819900)。

## 现状与真实样例

当前工作流把详情正文渲染为提示词，Codex 的 `turn/start` 只发送 `type: text`。TAPD 快照能读评论正文，`attachments` 目前固定返回空列表。截图路径和附件链接留在正文里，Codex 无法通过当前输入获得画面或文件内容。[TAPD 快照](../elixir/lib/symphony_elixir/tracker/tapd/tool_executor/typed_tools.ex#L953) · [Codex 首轮协议](../elixir/lib/symphony_elixir/agent_provider/codex/app_server/session_protocol.ex#L22)

已通过只读 API 验证缺陷 `1154044737001819900`「【战报】未启用战阵时，战报界面会默认显示原始战阵」包含以下内容。[TAPD 缺陷](https://www.tapd.cn/tapd_fe/54044737/bug/detail/1154044737001819900)

| 内容 | 在 TAPD 中的位置 | 已验证的读取方式 |
| --- | --- | --- |
| 界面截图 | 详情中的 `<img src="/tfl/captures/…png">` | `GET /files/get_image` 传入 `workspace_id` 和 `image_path`，再请求返回的 `download_url`，取得 1,384,807 字节的 PNG |
| `战报后端数据.txt` | 详情中的 `data-is-tapd-attachment="true"` 链接，附件 ID 为 `1154044737001186507` | `GET /attachments/down` 传入 `workspace_id` 和附件 `id`，再请求返回的 `download_url`，取得 250,820 字节、6,281 行的纯文本 |
| 评论截图 | 评论 `1154044737002665721` 的原始 `description`，页面显示在 2026-11-25 16:22 | 同一个 `GET /files/get_image`，取得 225,750 字节的图片。图片后的文字是 `提交：b2464e419c7bbc0926c16def0e3d8bbf59ed42e9` |
| 评论视频 | 评论 `1154044737002665738` 的 `<video>`，附件 ID `1154044737001186634` | `GET /attachments/down`，文件 `20261125162449_rec_.mp4`，`video/mp4`。最近一次下载为 2,540,699 字节，文件头 `ftypisom` |
| 评论 GIF | 评论 `1154044737002665765` 的 `<img src="/tfl/captures/…439.gif">`。页面只显示“图片过大暂不支持预览” | 同一个 `GET /files/get_image`，取得 1,464,785 字节，文件头 `GIF89a` |
| 复现步骤视频 | 详情【复现步骤】标题后的 `<video>`，附件 ID `1154044737001186635` | 同一个 `GET /attachments/down`，文件 `20261125162650_rec_.mp4`，`video/mp4`。最近一次下载为 516,583 字节，文件头同样是 `ftypisom` |

按缺陷 ID 查询附件列表时返回空列表。该 `.txt` 的 `entry_id` 为 `0`，需要从详情 HTML 提取附件 ID。评论图片也不在附件列表中。

视频格式包括 MP4 和 GIF。详情里的复现步骤视频和 16:25 的评论视频是 MP4。16:31 的评论 `1154044737002665765` 是已验证的 GIF，它使用图片标签，不使用 `<video>`。

### 评论图片的读取方法

2026-11-25 16:22 新增的评论可以用现有评论接口读到。

```text
GET /comments
  workspace_id=<当前项目>
  entry_type=bug
  entry_id=1154044737001819900
  order=created asc
```

返回一条顶层评论，`reply_id` 和 `root_id` 都是 `0`。图片只存在于原始 `description`，`title` 没有图片。原始结构如下。

```html
<p class="tox-clear-float"><img src="/tfl/captures/2026-11/tapd_54044737_base64_1795594833_117.png" style="max-width: 80%;" /></p>
```

读取步骤与详情图片相同。

1. 从 `<img src>` 取出以 `/tfl/` 开头的路径。`style` 只影响 TAPD 页面显示，不参与下载。
2. 调用 `GET /files/get_image`，传入 `workspace_id` 和 `image_path`。响应里的 `Attachment.type` 为 `tfl_image`，并给出 `file.tapd.cn` 临时 `download_url`。
3. 下载临时地址。这个评论文件的响应是通用 `image` 类型，文件头是 JPEG（`FF D8 FF E0`），虽然路径以 `.png` 结尾。保存文件和 `localImage.path` 以实际文件头为准，不能只信任 URL 后缀。
4. 评论正文中的相邻文字继续作为这张图片的来源说明，和详情图片按出现顺序一起发给 Codex。

现有 `CommentCodec.DescriptionDecoder` 会把评论 HTML 转成 Markdown，`img` 只保留子节点文本，`src` 在转换后消失。媒体提取必须使用 `/comments` 返回的原始 `description`，不能使用解码后的评论正文。

页面评论区按时间倒序显示。16:25 的评论是 TAPD 播放器，对应 MP4 评论 `1154044737002665738`。它下面 16:22 的评论是战阵界面截图，对应 `1154044737002665721`，截图下方的提交号必须和这张图片一起交给 Codex。两条评论都由王权在状态“新”添加。读取时按 `created asc` 保留评论顺序，不按页面从上到下的倒序打乱图片和视频的归属。

16:31 的 GIF 评论原始结构如下。

```html
<p>GIF:</p><p class="tox-clear-float"><img src="/tfl/captures/2026-11/tapd_54044737_base64_1795595499_439.gif" width="80%" /></p>
```

它走图片下载接口，不走 `/attachments/down`。`width` 只影响页面显示。下载结果文件头是 `GIF89a`，因此虽然标签是 `<img>`，仍按 GIF 视频处理，并把前面的文字 `GIF:` 作为来源说明。

TAPD 评论区因为这个 GIF 过大，内联位置只显示“图片过大暂不支持预览”和“请点击查看”。点击后打开的就是实际 GIF 内容。评论 HTML 中没有单独的点击地址，`<img src>` 已经指向该 GIF：`/tfl/captures/2026-11/tapd_54044737_base64_1795595499_439.gif`。读取时不能把页面占位图交给 Codex，而要继续用这个 `/tfl/` 路径调用 `GET /files/get_image`。已下载的 1,464,785 字节原文件头为 `GIF89a`，它就是点击后看到的内容，按 GIF 视频传递给 Codex。

### 视频的读取方法

当前两条 MP4 都不是 `/tfl/` 图片。原始 HTML 使用 TAPD 页面预览地址，评论 `1154044737002665738` 的结构如下。

```html
<video controls="controls" preload="none" video_original_width="300" video_original_height="150"
  src="https://www.tapd.cn/54044737/attachments/preview_attachments/1154044737001186634/bug_description"
  poster="https://www.tapd.cn/54044737/attachments/preview_video_poster/1154044737001186634">
  <source src="https://www.tapd.cn/54044737/attachments/preview_attachments/1154044737001186634/bug_description">
</video>
```

详情【复现步骤】下的视频使用相同标签，附件 ID 是 `1154044737001186635`。它紧跟标题【复现步骤】，位于【实际结果】和界面截图之前。`video` 与 `source` 的预览地址只用于提取附件 ID，不能直接下载。`poster` 传给 `GET /files/get_image` 会返回 422。

同一个缺陷里还有文本附件预览地址 `/attachments/preview_attachments/1154044737001186507/bug_description_attachment`。它和视频地址的差别只在最后一段。视频以 `/bug_description` 结束，文本附件以 `/bug_description_attachment` 结束。提取视频 ID 时必须限定 `<video>` 或 `<source>`，不能把所有 `preview_attachments/<ID>/` 都当成视频，否则 `战报后端数据.txt` 会被误判为 MP4。

读取步骤如下。

1. 只从 `<video>` 和 `<source>` 的地址中提取 `preview_attachments/<附件 ID>/bug_description`。同一视频的 `video` 与 `source` 只保留一次，并记录它前面最近的栏目标题。复现步骤视频的栏目是【复现步骤】。
2. 用 `GET /attachments?workspace_id=<项目>&entry_id=<缺陷 ID>&type=bug_description` 核对视频清单。这条查询能同时返回上述两个 MP4，`content_type` 都是 `video/mp4`，`entry_id` 是缺陷 ID。`type=bug` 的查询仍然返回空列表，不能用它判断没有视频。文本附件 `1154044737001186507` 的 `entry_id` 为 0，不会出现在这个列表。
3. 对 `<video>` 指向的附件调用 `GET /attachments/down`，再下载响应中的 `file.tapd.cn` 临时地址。`/tfl/` 图片和文本附件仍走各自原有接口。下载后按文件头分类，文件名和 `content_type` 只作提示。`ftyp` 归为 MP4，`GIF87a` 或 `GIF89a` 归为 GIF。两种都保留为视频。同一附件 ID 后续下载的字节数可能变化，缓存和验收以本次文件头为准，不以历史字节数或 `video/mp4` 声明判断文件是否正确。
4. `/tfl/` 路径以 `.gif` 结尾或下载后为 `GIF87a`、`GIF89a` 时，也归为 GIF 视频。附件列表除 `video/mp4` 外，接受 `image/gif` 和文件名以 `.gif` 结尾的记录，但列表只补齐 HTML 中没有出现的文件。最终格式仍以文件头为准。
5. 本机 `codex-cli 0.171.0` 的 `turn/start` 输入只有文本、图片和音频，没有视频输入。MP4 和 GIF 原文件都保存到 Codex 工作区，并在首轮正文中写明格式、来源栏目、文件名、大小和绝对路径。复现步骤视频必须标明属于【复现步骤】，不能和【实际结果】截图混为同一来源。
6. MP4 通过抽样帧让 Codex 感知画面，帧按来源顺序追加为 `localImage`。GIF 原文件本身也作为一张 `localImage` 发送。若 GIF 有多帧，再用同样的抽样帧补充动作过程。抽样依赖运行环境中的 `ffprobe` 与 `ffmpeg`。当前分析机没有这两个命令，实施时需要将其加入 Codex 执行环境。每个视频默认抽取均匀分布的 4 帧，并限制总帧数。无法抽样时，MP4 仍提供原文件路径，GIF 仍提供原文件和 `localImage`，并在正文标明没有额外画面帧。

`CommentCodec.DescriptionDecoder` 同样会丢弃 `video` 和 `source` 的地址。视频 ID 必须从原始详情和原始评论 HTML 提取。

## Codex 实际收到的内容

- **图片和视频画面**。在提示词中标明每张图片或视频帧属于详情还是哪条评论，并附上序号和附近的文字。静态图片与视频抽样帧都按相同顺序作为 `localImage` 加到 `turn/start.params.input`。视频原文件同时保留在工作区。
- **文本附件**。在首轮提示词内直接加入短附件的全文或长附件的预览，并标明文件名、所属详情或评论、行数及完整文件路径。长附件完整保存在 Codex 工作区，供它按行或按关键词读取。建议以 **16 KiB 或 200 行，先到为准** 作为单文件预览初始值，另设每轮的总预览预算。样例中的 6,281 行因此可以按需读取。
- **读取失败**。在首轮上下文标明具体哪项资料缺失及原因。成功的图片、文本附件和原任务正文继续交给 Codex。

```json
{
  "input": [
    {"type": "text", "text": "原工作流提示词\n\n详情 · 实际结果 · 图片 1\n详情 · 战报后端数据.txt · 6281 行\n评论 1154044737002665721 · 图片 2\n完整文件位置及正文预览：…"},
    {"type": "localImage", "path": "/workspace/.symphony/tapd-media/image-1.png"},
    {"type": "localImage", "path": "/workspace/.symphony/tapd-media/image-2.jpg"}
  ]
}
```

从本机 `codex-cli 0.171.0` 导出的协议 Schema 已确认 `localImage` 的必填字段为 `type` 和 `path`。实际部署的 Codex 版本与所选模型的图像输入能力由实施验收确认。

## 实施步骤

### 1. 读取详情与评论并提取媒体

- 在 Core 的通用 TAPD 读取链路实现媒体准备逻辑。复用现有 TAPD 详情与评论读取路径，按当前工作项类型和 ID 获取原始富文本。确认评论解码会保留哪些标签和属性，在富文本被转换之前提取相关信息。评论沿用当前工作流的读取范围。Lite 只负责现有扩展的装配与配置，不增加图片、文本附件或 GitLab 专用分支。
- 复用项目已有的 Floki HTML 解析器。识别详情和评论原始 HTML 中的 `/tfl/` 图片、带 `data-is-tapd-attachment` 标记的链接，以及 `video` 和 `source` 的 `preview_attachments/<ID>/bug_description` 地址。记录文件名、声明类型、来源及出现位置。图片、文本附件和视频都在 `DescriptionDecoder` 之前提取。再用 `type=bug_description` 的附件列表补齐 MP4 和 GIF，避免页面 HTML 与附件记录不一致。
- 保留图片与文字的对应关系。重复引用在各自位置保留来源，同一文件只下载一次。

### 2. 下载并放到 Codex 执行环境

- 用现有 TAPD API 凭据向 TAPD API 请求下载信息。仅从经验证的 TAPD 文件域下载，重定向也校验目标，下载阶段不转发 TAPD API 凭据。以实际文件格式判断图片和纯文本，避免把登录页当作附件。
- 给下载设置合理的超时、数量和大小上限。文本按 UTF-8 读取并处理 BOM。视频按 `ftyp` 或 `GIF87a`、`GIF89a` 文件头分类，并用执行环境中的 `ffprobe` 读取时长和分辨率，再用 `ffmpeg` 抽取有限帧。编码无法识别、格式超出范围或超限时记为该项目的读取失败。
- 将原文件写入当前任务工作区的运行目录，例如 `.symphony/tapd-media/`，与目标 Git 仓库目录分开。Codex 在 SSH 或 worker 上运行时，文件需落到同一执行端，传给 Codex 的路径以该执行端为准。完成写入后再发布文件路径，重试时使用当前资料，沿用工作区清理生命周期。
- 日志记录来源类型、文件大小及失败原因。临时签名地址、凭据和正文只在各自需要的环节使用，日志及附件清单保留必要元数据。

### 3. 组装并发送首轮输入

- 在准备好工作区之后、Codex 开始处理任务之前运行媒体准备。候选轮询保持轻量，首轮 `turn/start` 发送前完成各项读取或记录失败。
- 保留已有工作流提示词的任务与流程说明，追加带来源标记的图文上下文。按图片序号构造 `localImage` 输入。文本预览与完整文件路径一并发送，图片和附件内容作为工单资料供 Codex 分析。
- 首期纳入启动时已存在的评论。相同 Codex 线程的继续轮次沿用首轮上下文，新执行读取当时的详情和评论。运行中自动补发新评论媒体列为后续增强。

### 4. 接入边界

| 归属 | 实施内容 |
| --- | --- |
| Lite 扩展 | 现有 Lite 工作流的装配、配置和扩展侧回归测试。不得实现 TAPD 媒体规则或增加 GitLab 专用分支 |
| Maestro Core | TAPD 媒体解析、下载、清单和通用任务输入准备接口。若缺少传递能力，只新增通用的任务输入准备接口与文本、工作区图片路径的传递契约，并用非 Lite 的 fake provider 或扩展测试覆盖 |
| Codex provider | 把通用图片路径映射为 `localImage`，继续通过现有 app-server 会话发送 `turn/start` |

原版 Maestro 本地检出的 `33c970b` 也缺少这条 TAPD 媒体输入链路。首期在 Core 的通用 TAPD 与 Codex 输入链路交付，Lite 工作流通过现有装配自动获得该能力。`tapd_issue_snapshot` 的媒体清单可作为后续工具能力，首轮交付由工作区准备和 Codex 输入链路直接完成。[扩展边界规则](../extensions/maestro_tapd_gitlab_lite/AGENTS.md)

## 验收与实施顺序

1. **先验证读取**。用脱敏 HTML 与模拟 HTTP 响应重现 `entry_id=0` 的详情文本附件、详情 `/tfl/` 截图、评论 `1154044737002665721` 的图片及提交号、评论 `1154044737002665738` 的 MP4、评论 `1154044737002665765` 的 `/tfl/*.gif`，以及紧跟【复现步骤】的 `<video><source>`。验证 `created asc` 不会把页面倒序显示错配到媒体上，原始 HTML 在 Markdown 解码前保留地址，`.png` 路径按文件头识别为 JPEG，`GIF89a` 即使来自 `<img>` 也归为 GIF 视频。只有以 `/bug_description` 结束的视频地址解析为视频 ID，`bug_description_attachment` 仍解析为文本附件。`type=bug` 的空列表不会覆盖 `type=bug_description` 返回的 MP4。同时覆盖来源、顺序、去重和下载错误。
2. **再验证实际发送**。用模拟 Codex app-server 捕获首轮 `turn/start`，断言短文本全文或长文本预览、MP4 与 GIF 的文件路径确实在 `text` 输入中。静态图片、GIF 原文件和视频抽样帧的 `localImage.path` 指向真实文件且顺序与正文一致。读取路径上的完整文本、原始 MP4 和原始 GIF，确认它们没有被截断。覆盖 `ffmpeg` 不可用时的降级结果，以及本地和 worker 路径。
3. **验证回归**。覆盖全为纯文本的工作项、部分媒体不可读的工作项和禁用扩展的流程。检查附件目录与目标仓库的隔离。若新增 Core 接口，运行非 Lite 契约测试、`mix specs.check`、架构测试和扩展边界审计。
4. **确认 Codex 感知效果**。在明确授权的只读验收流程中，用战报缺陷验证 Codex 能描述截图里可见的现象，并能结合文本预览与完整 `.txt` 找到指定字段。详情和评论双来源由自动测试分别验证。

其他二进制文档和运行中新评论的自动补发属于后续阶段。首期交付截图、可解码文本附件，以及详情和评论中的 MP4 与 GIF 原文件和抽样帧。

## 战报缺陷验收样本

实现完成后，用上述链接做一次真实 TAPD 只读运行。运行前重新读取详情和评论，因为附件内容可能变化。Codex 首轮必须同时获得下表中的文字、图片、两段 MP4 和一段 GIF。

| 顺序 | Codex 应感知的内容 | 传递方式 |
| --- | --- | --- |
| 1 | 详情中的期望结果、测试环境、账号和实际结果等文字 | 首轮 `text` 输入保留可读正文 |
| 2 | 【复现步骤】下的 `20261125162650_rec_.mp4` | 正文标明栏目、文件名和绝对路径。抽样帧按顺序作为 `localImage` |
| 3 | 【实际结果】下的界面截图 | 紧随复现步骤视频的 `localImage` |
| 4 | 详情中的 `战报后端数据.txt`，当前 6,281 行 | 首轮正文包含不超过 16 KiB 或 200 行的预览、总行数和完整文件绝对路径 |
| 5 | 16:22 评论 `1154044737002665721` 的战阵截图和文字 `提交：b2464e419c7bbc0926c16def0e3d8bbf59ed42e9` | 提交号在 `text` 中与该图片序号相邻，图片作为对应 `localImage` |
| 6 | 16:25 评论 `1154044737002665738` 的 `20261125162449_rec_.mp4` | 正文标明评论和时间。原 MP4 保留在工作区，抽样帧作为 `localImage` |
| 7 | 16:31 评论 `1154044737002665765` 的文字 `GIF:` 和 1,464,785 字节 GIF | 忽略页面“图片过大”占位图。GIF 原文件既保存在工作区，又作为 `localImage`。可抽帧时再追加抽样帧 |

传递顺序按详情在前、评论 `created asc` 在后排列。不能按 TAPD 页面评论区从上到下的倒序重新配对。首轮 `turn/start.params.input` 的第一条是完整文字上下文，后面的 `localImage.path` 必须指向 Codex 实际工作区中的文件，并且文件头分别符合 PNG 或 JPEG、MP4 的 `ftyp`、GIF 的 `GIF89a`。

真实链接验证通过的标准是 Codex 能把这些资料关联起来描述问题。它应识别复现步骤视频和实际结果截图的关系，看到 16:22 评论截图中的战阵界面，读到该评论提交号，知道 16:25 评论是一段 MP4，并看到 16:31 的 GIF 内容。它还应能从 `战报后端数据.txt` 的预览或工作区完整文件中定位数据。页面预览失败、`/tfl/` 相对路径或 `www.tapd.cn` 预览地址出现在最终输入中，都视为没有传递成功。

自动测试使用脱敏夹具覆盖解析、下载、顺序和 `turn/start` 结构。这条真实链接不进入自动化测试，只在实现完成后由操作者显式运行一次只读验收。
