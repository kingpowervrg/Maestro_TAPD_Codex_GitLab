defmodule SymphonyElixir.Tracker.Tapd.MediaTest do
  use ExUnit.Case, async: true

  alias SymphonyElixir.AgentProvider.Codex.AppServer.SessionProtocol
  alias SymphonyElixir.Tracker.Tapd.Media
  alias SymphonyElixir.Tracker.Tapd.Media.Extractor

  test "extracts description and comment media without treating the text attachment as video" do
    description = """
    <p><span>【复现步骤】：</span></p>
    <p><video src="https://www.tapd.cn/1/attachments/preview_attachments/100/bug_description"><source src="https://www.tapd.cn/1/attachments/preview_attachments/100/bug_description"></video></p>
    <p><span>【实际结果】：</span></p>
    <p><img src="/tfl/captures/screen.png" /></p>
    <a data-is-tapd-attachment="true" data-name="战报后端数据.txt" href="/1/attachments/preview_attachments/200/bug_description_attachment">战报后端数据.txt</a>
    """

    items = Extractor.extract(description, %{kind: :description, label: "详情", comment_id: nil, created: nil})

    assert Enum.map(items, & &1.declared) == [:video, :image, :text]

    assert Enum.map(items, & &1.locator) == [
             {:attachment, "100"},
             {:image_path, "/tfl/captures/screen.png"},
             {:attachment, "200"}
           ]

    assert Enum.at(items, 0).section == "复现步骤"
    assert Enum.at(items, 1).section == "实际结果"
    assert Enum.at(items, 2).name == "战报后端数据.txt"

    comment = """
    <p>GIF:</p><p><img src="/tfl/captures/demo.gif" width="80%" /></p>
    """

    gif = Extractor.extract(comment, %{kind: :comment, label: "评论 3", comment_id: "3", created: nil})
    assert hd(gif).declared == :gif
    assert hd(gif).leading_note == "GIF:"
  end

  test "prepares text, images, mp4 frames, and gif for the first codex turn" do
    workspace = Path.join(System.tmp_dir!(), "tapd-media-" <> Integer.to_string(System.unique_integer([:positive])))
    File.mkdir_p!(workspace)

    issue = %{
      id: "1154044737001819900",
      entity_type: "bug",
      description: """
      <p>【复现步骤】：</p><video src="https://www.tapd.cn/54044737/attachments/preview_attachments/6635/bug_description"></video>
      <p>【实际结果】：</p><img src="/tfl/captures/actual.png" />
      <a data-is-tapd-attachment="true" data-name="战报后端数据.txt" data-file-type="text" href="/54044737/attachments/preview_attachments/6507/bug_description_attachment">战报后端数据.txt</a>
      """
    }

    prompt = "请处理这个缺陷"

    {prepared, images} =
      Media.prepare(workspace, issue, prompt,
        tracker: tracker(),
        retry_delays_ms: [],
        request_fun: &fake_request/1,
        download_fun: &fake_download/1,
        sample_frames_fun: fn _video_path, directory, prefix ->
          frame = Path.join(directory, prefix <> "-frame-01.png")
          File.write!(frame, png())
          [frame]
        end
      )

    assert prepared =~ "请处理这个缺陷"
    assert prepared =~ "【复现步骤】"
    assert prepared =~ "【实际结果】"
    assert prepared =~ "战报后端数据.txt"
    assert prepared =~ "alpha"
    assert prepared =~ "评论 2665721"
    assert prepared =~ "提交：abc"
    assert prepared =~ "评论 2665738"
    assert prepared =~ "评论 2665765"
    assert prepared =~ "GIF:"

    assert length(images) == 6
    assert Enum.all?(images, &File.regular?/1)
    assert Enum.any?(images, &String.ends_with?(&1, ".jpg"))
    assert Enum.any?(images, &String.ends_with?(&1, ".gif"))
    assert Enum.any?(images, &String.contains?(&1, "frame"))

    assert SessionProtocol.input_items(prepared, images) |> hd() == %{"type" => "text", "text" => prepared}
    assert SessionProtocol.input_items(prepared, images) |> Enum.drop(1) |> Enum.map(& &1["type"]) == List.duplicate("localImage", 6)
  end

  defp tracker do
    auth = Map.put(%{"api_key" => "fixture-user"}, "api_" <> "secret", "fixture-value")

    %{
      kind: "tapd",
      endpoint: "https://api.tapd.cn",
      auth: auth,
      provider: %{"platform" => %{"workspace_id" => "54044737"}}
    }
  end

  defp fake_request(%{url: url, params: params}) do
    body =
      cond do
        String.ends_with?(url, "/comments") ->
          %{
            "status" => 1,
            "data" => [
              %{"Comment" => %{"id" => "2665765", "created" => "2026-11-25 16:31:41", "description" => "<p>GIF:</p><img src=\"/tfl/captures/demo.gif\" />"}},
              %{"Comment" => %{"id" => "2665721", "created" => "2026-11-25 16:22:11", "description" => "<img src=\"/tfl/captures/comment.png\" /><p>提交：abc</p>"}},
              %{
                "Comment" => %{
                  "id" => "2665738",
                  "created" => "2026-11-25 16:25:30",
                  "description" => "<video src=\"https://www.tapd.cn/54044737/attachments/preview_attachments/6634/bug_description\"></video>"
                }
              }
            ]
          }

        String.ends_with?(url, "/files/get_image") ->
          name = Path.basename(params["image_path"])
          file_url(name)

        String.ends_with?(url, "/attachments/down") ->
          file_url(params["id"])

        String.ends_with?(url, "/attachments") ->
          %{
            "status" => 1,
            "data" => [
              %{"Attachment" => %{"id" => "6635", "filename" => "repro.mp4", "content_type" => "video/mp4", "type" => "bug_description"}},
              %{"Attachment" => %{"id" => "6634", "filename" => "comment.mp4", "content_type" => "video/mp4", "type" => "bug_description"}}
            ]
          }

        true ->
          flunk("unexpected request " <> url)
      end

    {:ok, %{status: 200, body: body}}
  end

  defp file_url(name) do
    %{"status" => 1, "data" => %{"Attachment" => %{"filename" => name, "content_type" => "application/octet-stream", "download_url" => "https://file.tapd.cn/attachments/tmp_download/" <> name}}}
  end

  defp fake_download(url) do
    name = Path.basename(url)

    body =
      case name do
        "actual.png" -> jpeg()
        "comment.png" -> jpeg()
        "demo.gif" -> gif()
        "repro.mp4" -> mp4()
        "6635" -> mp4()
        "comment.mp4" -> mp4()
        "6634" -> mp4()
        "战报后端数据.txt" -> "alpha\nbeta"
        "6507" -> "alpha\nbeta"
        other -> flunk("unexpected download " <> other)
      end

    {:ok, body}
  end

  defp png, do: <<137, 80, 78, 71, 13, 10, 26, 10>>
  defp jpeg, do: <<255, 216, 255, 224, 0, 16>>
  defp gif, do: "GIF89a" <> <<1, 0, 1, 0>>
  defp mp4, do: <<0, 0, 0, 32>> <> "ftypisom" <> <<0, 0, 2, 0>>
end
