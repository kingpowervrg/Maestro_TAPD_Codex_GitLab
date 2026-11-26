defmodule SymphonyElixir.Tracker.Tapd.Media do
  @moduledoc false

  alias SymphonyElixir.Platform.SSH
  alias SymphonyElixir.Tracker.Config, as: TrackerConfig
  alias SymphonyElixir.Tracker.Tapd.Client
  alias SymphonyElixir.Tracker.Tapd.Client.Paths
  alias SymphonyElixir.Tracker.Tapd.Media.Extractor
  alias SymphonyElixir.Workspace.GitExclude

  @max_per_kind 8
  @max_image_bytes 10_485_760
  @max_text_bytes 5_242_880
  @max_video_bytes 31_457_280
  @preview_lines 200
  @preview_bytes 16_384
  @download_host "file.tapd.cn"

  @spec prepare(Path.t(), map(), String.t(), keyword()) :: {String.t(), [String.t()]}
  def prepare(workspace, issue, prompt, opts \\ []) when is_binary(workspace) and is_binary(prompt) and is_list(opts) do
    case resolve_tracker(opts) do
      {:ok, tracker} ->
        if tapd?(tracker) do
          safe_prepare(workspace, issue, prompt, tracker, opts)
        else
          {prompt, []}
        end

      :skip ->
        {prompt, []}
    end
  end

  defp safe_prepare(workspace, issue, prompt, tracker, opts) do
    do_prepare(workspace, issue, prompt, tracker, opts)
  rescue
    error ->
      {prompt <> failure_banner(Exception.message(error)), []}
  end

  defp do_prepare(workspace, issue, prompt, tracker, opts) do
    issue_id = issue_id(issue)

    if is_binary(issue_id) and issue_id != "" do
      items = collect_items(issue, tracker, opts)
      {kept, dropped} = limit_items(items)
      directory = media_directory(workspace, issue_id)
      File.mkdir_p!(directory)
      GitExclude.ensure_entry(workspace, ".symphony/tapd-media/")
      stored = Enum.with_index(kept, 1) |> Enum.map(fn {item, index} -> store_item(item, index, directory, tracker, opts) end)
      copy_result = copy_to_worker(directory, workspace, issue_id, opts)
      {appendix, paths} = render(stored, dropped, copy_result)
      {prompt <> appendix, paths}
    else
      {prompt, []}
    end
  end

  defp collect_items(issue, tracker, opts) do
    description = issue_value(issue, :description) || ""
    description_items = Extractor.extract(description, %{kind: :description, label: "详情", comment_id: nil, created: nil})
    comment_items = fetch_comments(issue, tracker, opts)
    html_items = description_items ++ comment_items
    html_items ++ missing_list_items(html_items, issue, tracker, opts)
  end

  defp fetch_comments(issue, tracker, opts) do
    params = %{
      "entry_type" => comment_entry_type(issue),
      "entry_id" => issue_id(issue),
      "order" => "created asc",
      "limit" => "50"
    }

    case Client.request("GET", Paths.comments(), params, request_opts(tracker, opts)) do
      {:ok, body} ->
        body
        |> comment_rows()
        |> Enum.sort_by(&(&1["created"] || ""))
        |> Enum.flat_map(&comment_items/1)

      {:error, reason} ->
        [
          %{
            declared: :error,
            locator: {:note, "comments"},
            name: nil,
            source: %{kind: :comment, label: "评论", comment_id: nil, created: nil},
            section: nil,
            leading_note: "",
            trailing_note: "",
            failure: inspect(reason)
          }
        ]
    end
  end

  defp comment_items(comment) do
    source = %{
      kind: :comment,
      label: "评论 " <> to_string(comment["id"] || ""),
      comment_id: to_string(comment["id"] || ""),
      created: comment["created"]
    }

    Extractor.extract(comment["description"] || "", source)
  end

  defp missing_list_items(items, issue, tracker, opts) do
    known =
      MapSet.new(items, fn item ->
        case item.locator do
          {:attachment, id} -> id
          _locator -> nil
        end
      end)

    case Client.request(
           "GET",
           Paths.attachments(),
           %{"type" => "bug_description", "entry_id" => issue_id(issue), "limit" => "50"},
           request_opts(tracker, opts)
         ) do
      {:ok, body} ->
        body
        |> attachment_rows()
        |> Enum.flat_map(&list_item(&1, known))

      {:error, _reason} ->
        []
    end
  end

  defp list_item(attachment, known) do
    id = to_string(attachment["id"] || "")
    name = attachment["filename"]
    content_type = String.downcase(to_string(attachment["content_type"] || ""))
    filename = String.downcase(to_string(name || ""))

    declared =
      cond do
        id == "" or MapSet.member?(known, id) -> nil
        content_type == "video/mp4" or String.ends_with?(filename, ".mp4") -> :video
        content_type == "image/gif" or String.ends_with?(filename, ".gif") -> :gif
        true -> nil
      end

    if declared do
      [
        %{
          declared: declared,
          locator: {:attachment, id},
          name: name,
          source: %{kind: :attachment, label: "附件列表", comment_id: nil, created: nil},
          section: nil,
          leading_note: "",
          trailing_note: ""
        }
      ]
    else
      []
    end
  end

  defp store_item(%{failure: reason} = item, _index, _directory, _tracker, _opts) do
    %{item: item, status: :error, reason: reason, path: nil, format: nil, frames: [], preview: nil, line_count: nil}
  end

  defp store_item(item, index, directory, tracker, opts) do
    with {:ok, filename, bytes} <- download_item(item, tracker, opts),
         {:ok, format} <- classify(bytes, item),
         :ok <- size_ok?(format, byte_size(bytes)),
         {:ok, path} <- write_original(directory, index, filename, format, bytes),
         {:ok, frames} <- maybe_frames(format, path, directory, index, opts) do
      preview = if format == :text, do: text_preview(bytes), else: nil

      %{
        item: %{item | name: item.name || filename},
        status: :ok,
        reason: nil,
        path: path,
        format: format,
        frames: frames,
        preview: preview,
        line_count: if(format == :text, do: line_count(bytes), else: nil)
      }
    else
      {:error, reason} ->
        %{item: item, status: :error, reason: reason_text(reason), path: nil, format: nil, frames: [], preview: nil, line_count: nil}
    end
  end

  defp download_item(item, tracker, opts) do
    case item.locator do
      {:image_path, path} -> download_image(path, tracker, opts)
      {:attachment, id} -> download_attachment(id, tracker, opts)
      _locator -> {:error, :unsupported_locator}
    end
  end

  defp download_image(path, tracker, opts) do
    with {:ok, body} <- Client.request("GET", Paths.image_download(), %{"image_path" => path}, request_opts(tracker, opts)),
         {:ok, url, filename, _type} <- remote_file(body, Path.basename(path)),
         {:ok, bytes} <- fetch_url(url, opts) do
      {:ok, filename, bytes}
    end
  end

  defp download_attachment(id, tracker, opts) do
    with {:ok, body} <- Client.request("GET", Paths.attachment_download(), %{"id" => id}, request_opts(tracker, opts)),
         {:ok, url, filename, _type} <- remote_file(body, id),
         {:ok, bytes} <- fetch_url(url, opts) do
      {:ok, filename, bytes}
    end
  end

  defp remote_file(body, fallback_name) do
    attachment = get_in(body, ["data", "Attachment"]) || %{}
    url = attachment["download_url"]
    filename = attachment["filename"] || fallback_name

    if is_binary(url) and allowed_url?(url) do
      {:ok, url, filename, attachment["content_type"]}
    else
      {:error, :unexpected_download_url}
    end
  end

  defp fetch_url(url, opts) do
    case Keyword.get(opts, :download_fun) do
      fun when is_function(fun, 1) -> fun.(url)
      _fun -> default_download(url)
    end
  end

  defp default_download(url) do
    case Req.get(url, decode_body: false, redirect: false, receive_timeout: 60_000) do
      {:ok, %{status: 200, body: body}} -> {:ok, IO.iodata_to_binary(body)}
      {:ok, %{status: status}} -> {:error, {:http_status, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp classify(bytes, item) do
    cond do
      gif?(bytes) -> {:ok, :gif}
      png?(bytes) -> {:ok, :png}
      jpeg?(bytes) -> {:ok, :jpeg}
      mp4?(bytes) -> {:ok, :mp4}
      item.declared == :text and text?(bytes) -> {:ok, :text}
      true -> {:error, :unrecognized_media}
    end
  end

  defp size_ok?(:text, size) when size <= @max_text_bytes, do: :ok
  defp size_ok?(format, size) when format in [:png, :jpeg, :gif] and size <= @max_image_bytes, do: :ok
  defp size_ok?(:mp4, size) when size <= @max_video_bytes, do: :ok
  defp size_ok?(_format, _size), do: {:error, :media_too_large}

  defp write_original(directory, index, filename, format, bytes) do
    path = Path.join(directory, Integer.to_string(index) <> "-" <> safe_name(filename, format))
    File.write!(path, bytes)
    {:ok, path}
  end

  defp maybe_frames(format, path, directory, index, opts) when format in [:mp4, :gif] do
    frames =
      case Keyword.get(opts, :sample_frames_fun) do
        fun when is_function(fun, 3) -> fun.(path, directory, Integer.to_string(index))
        _fun -> default_frames(format, path, directory, index)
      end

    {:ok, List.wrap(frames)}
  end

  defp maybe_frames(_format, _path, _directory, _index, _opts), do: {:ok, []}

  defp default_frames(_format, path, directory, index) do
    SymphonyElixir.Media.FrameSampler.sample(path, directory, Integer.to_string(index))
  end

  defp render(stored, dropped, copy_result) do
    visual = visual_entries(stored)
    blocks = Enum.map(stored, &block(&1, visual))
    dropped_line = if dropped > 0, do: ["其余 " <> Integer.to_string(dropped) <> " 项媒体超过每类 8 个的上限，未读取。"], else: []
    copy_line = copy_lines(copy_result)
    lines = Enum.reject(blocks ++ dropped_line ++ copy_line, &(&1 == ""))

    if lines == [] do
      {"", []}
    else
      appendix = "\n\nTAPD 媒体资料\n\n" <> Enum.join(lines, "\n\n") <> "\n"
      {appendix, Enum.map(visual, & &1.path)}
    end
  end

  defp visual_entries(stored) do
    stored
    |> Enum.flat_map(fn
      %{status: :ok, format: format, path: path, frames: _frames} when format in [:png, :jpeg] ->
        [%{path: path, label: "图片"}]

      %{status: :ok, format: :gif, path: path, frames: frames} ->
        [%{path: path, label: "GIF"} | Enum.map(frames, &%{path: &1, label: "GIF 画面"})]

      %{status: :ok, format: :mp4, frames: frames} ->
        Enum.map(frames, &%{path: &1, label: "视频画面"})

      _stored ->
        []
    end)
    |> Enum.with_index(1)
    |> Enum.map(fn {entry, number} -> Map.put(entry, :number, number) end)
  end

  defp block(%{status: :error, item: item, reason: reason}, _visual) do
    heading(item) <> "\n读取失败：" <> to_string(reason)
  end

  defp block(%{status: :ok, format: :text, item: item, path: path, preview: preview, line_count: line_count}, _visual) do
    {excerpt, truncated} = preview

    [
      heading(item),
      "完整文件：" <> path,
      "总行数：" <> Integer.to_string(line_count),
      if(truncated, do: "预览已截断，请读取完整文件。", else: "预览为全文。"),
      excerpt
    ]
    |> Enum.join("\n")
  end

  defp block(%{status: :ok, item: item, path: path, format: format, frames: frames}, visual) do
    numbers =
      visual
      |> Enum.filter(fn entry -> entry.path == path or entry.path in frames end)
      |> Enum.map(&("图片 " <> Integer.to_string(&1.number)))

    picture_line = if numbers == [], do: "没有可内联的画面帧。", else: "画面：" <> Enum.join(numbers, "、")

    [heading(item), "文件：" <> path, "格式：" <> Atom.to_string(format), picture_line, notes(item)]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n")
  end

  defp heading(item) do
    source = item.source.label
    section = if item.section, do: "【" <> item.section <> "】", else: nil
    name = item.name
    [source, section, declared_label(item.declared), name] |> Enum.reject(&is_nil/1) |> Enum.join(" · ")
  end

  defp notes(item) do
    [item.leading_note, item.trailing_note]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" ")
  end

  defp declared_label(:image), do: "图片"
  defp declared_label(:gif), do: "GIF"
  defp declared_label(:video), do: "视频"
  defp declared_label(:text), do: "文本附件"
  defp declared_label(:error), do: "评论读取"
  defp declared_label(_declared), do: "媒体"

  defp text_preview(bytes) do
    text = :unicode.characters_to_binary(bytes)
    lines = String.split(text, <<10>>)

    {kept, _used, truncated} =
      Enum.reduce_while(lines, {[], 0, false}, fn line, {acc, bytes_used, _truncated} ->
        next = bytes_used + byte_size(line) + 1

        cond do
          length(acc) >= @preview_lines -> {:halt, {acc, bytes_used, true}}
          next > @preview_bytes and acc != [] -> {:halt, {acc, bytes_used, true}}
          true -> {:cont, {[line | acc], next, false}}
        end
      end)

    {Enum.join(Enum.reverse(kept), <<10>>), truncated or length(kept) < length(lines)}
  end

  defp line_count(bytes), do: length(String.split(:unicode.characters_to_binary(bytes), <<10>>))

  defp limit_items(items) do
    {kept, dropped, _counts} =
      Enum.reduce(items, {[], 0, %{image: 0, video: 0, text: 0}}, fn item, {kept, dropped, counts} ->
        if item.declared == :error do
          {[item | kept], dropped, counts}
        else
          bucket = bucket(item.declared)
          count = Map.fetch!(counts, bucket)

          if count < @max_per_kind do
            {[item | kept], dropped, Map.put(counts, bucket, count + 1)}
          else
            {kept, dropped + 1, counts}
          end
        end
      end)

    {Enum.reverse(kept), dropped}
  end

  defp bucket(:text), do: :text
  defp bucket(declared) when declared in [:video, :gif], do: :video
  defp bucket(_declared), do: :image

  defp copy_to_worker(directory, workspace, _issue_id, opts) do
    case Keyword.get(opts, :worker_host) do
      host when is_binary(host) and host != "" ->
        parent = Path.join([workspace, ".symphony", "tapd-media"])

        with {:ok, {_output, 0}} <- SSH.run(host, "mkdir -p " <> shell_quote(parent)),
             {:ok, {_output, 0}} <- SSH.copy_dir(host, directory, parent) do
          :ok
        else
          other -> {:error, other}
        end

      _host ->
        :local
    end
  end

  defp copy_lines(:ok), do: []
  defp copy_lines(:local), do: []
  defp copy_lines({:error, reason}), do: ["媒体目录未能复制到 Codex 执行端：" <> inspect(reason)]

  defp media_directory(workspace, issue_id) do
    Path.join([workspace, ".symphony", "tapd-media", safe_component(issue_id)])
  end

  defp safe_component(value) do
    cleaned = String.replace(value, ~r/[^A-Za-z0-9_-]/, "")
    if cleaned == "", do: "issue", else: cleaned
  end

  defp safe_name(filename, format) do
    base = filename |> to_string() |> Path.basename() |> Path.rootname()
    cleaned = String.replace(base, ~r/[^A-Za-z0-9._\p{Han}-]/u, "_")
    extension = extension(format)

    cond do
      cleaned == "" -> "media" <> extension
      String.ends_with?(String.downcase(cleaned), extension) -> cleaned
      true -> cleaned <> extension
    end
  end

  defp extension(:png), do: ".png"
  defp extension(:jpeg), do: ".jpg"
  defp extension(:gif), do: ".gif"
  defp extension(:mp4), do: ".mp4"
  defp extension(:text), do: ".txt"
  defp extension(_format), do: ".bin"

  defp gif?(<<"GIF87a", _rest::binary>>), do: true
  defp gif?(<<"GIF89a", _rest::binary>>), do: true
  defp gif?(_bytes), do: false

  defp png?(<<137, 80, 78, 71, _rest::binary>>), do: true
  defp png?(_bytes), do: false

  defp jpeg?(<<255, 216, 255, _rest::binary>>), do: true
  defp jpeg?(_bytes), do: false

  defp mp4?(bytes) when is_binary(bytes) do
    bytes |> binary_part(0, min(byte_size(bytes), 32)) |> String.contains?("ftyp")
  end

  defp text?(bytes) do
    case :unicode.characters_to_binary(bytes) do
      result when is_binary(result) -> true
      _other -> false
    end
  end

  defp allowed_url?(url) do
    case URI.parse(url) do
      %URI{scheme: "https", host: @download_host} -> true
      _uri -> false
    end
  end

  defp comment_rows(%{"data" => data}) when is_list(data) do
    Enum.map(data, fn
      %{"Comment" => comment} when is_map(comment) -> stringify(comment)
      comment when is_map(comment) -> stringify(comment)
    end)
  end

  defp comment_rows(_body), do: []

  defp attachment_rows(%{"data" => data}) when is_list(data) do
    Enum.map(data, fn
      %{"Attachment" => attachment} when is_map(attachment) -> stringify(attachment)
      attachment when is_map(attachment) -> stringify(attachment)
    end)
  end

  defp attachment_rows(_body), do: []

  defp stringify(map) do
    Map.new(map, fn {key, value} -> {to_string(key), value} end)
  end

  defp request_opts(tracker, opts) do
    [
      tracker: tracker,
      normalize_response: false,
      retry_delays_ms: Keyword.get(opts, :retry_delays_ms, [1_000, 2_000, 5_000]),
      request_fun: Keyword.get(opts, :request_fun, &Client.Request.default_request/1)
    ]
  end

  defp resolve_tracker(opts) do
    case Keyword.fetch(opts, :tracker) do
      {:ok, tracker} ->
        {:ok, tracker}

      :error ->
        case TrackerConfig.current() do
          {:ok, tracker} -> {:ok, tracker}
          {:error, _reason} -> :skip
        end
    end
  end

  defp tapd?(%{kind: "tapd"}), do: true
  defp tapd?(%{"kind" => "tapd"}), do: true
  defp tapd?(_tracker), do: false

  defp comment_entry_type(issue) do
    if issue_value(issue, :entity_type) == "bug", do: "bug", else: "stories"
  end

  defp issue_id(issue), do: issue_value(issue, :id)

  defp issue_value(issue, key) when is_map(issue) do
    Map.get(issue, key) || Map.get(issue, Atom.to_string(key))
  end

  defp reason_text(reason) when is_binary(reason), do: reason
  defp reason_text(reason), do: inspect(reason)

  defp failure_banner(message), do: "\n\nTAPD 媒体资料\n\n读取失败：" <> message <> "\n"

  defp shell_quote(value) do
    "'" <> String.replace(value, "'", "'\"'\"'") <> "'"
  end
end
