defmodule SymphonyElixir.Tracker.Tapd.Media.Extractor do
  @moduledoc false

  @video_pattern ~r{/preview_attachments/(\d+)/bug_description(?:$|\?)}
  @text_pattern ~r{/preview_attachments/(\d+)/bug_description_attachment(?:$|\?)}
  @section_pattern ~r/【([^】]+)】/u

  @spec extract(String.t(), map()) :: [map()]
  def extract(html, source) when is_binary(html) and is_map(source) do
    case Floki.parse_fragment(html) do
      {:ok, nodes} ->
        nodes
        |> walk([])
        |> Enum.reverse()
        |> contextualize(source)

      _other ->
        []
    end
  end

  def extract(_html, _source), do: []

  defp walk([], events), do: events

  defp walk([node | rest], events) do
    walk(rest, walk_node(node, events))
  end

  defp walk_node(text, events) when is_binary(text) do
    case String.trim(text) do
      "" -> events
      trimmed -> [{:text, trimmed} | events]
    end
  end

  defp walk_node({"video", attrs, children}, events) do
    case video_id(attrs, children) do
      nil -> walk(children, events)
      id -> [{:item, reference(:video, {:attachment, id}, nil)} | events]
    end
  end

  defp walk_node({"img", attrs, _children}, events) do
    case attribute(attrs, "src") do
      "/tfl/" <> _rest = src ->
        declared = if String.ends_with?(String.downcase(src), ".gif"), do: :gif, else: :image
        [{:item, reference(declared, {:image_path, src}, Path.basename(src))} | events]

      _src ->
        events
    end
  end

  defp walk_node({"a", attrs, children}, events) do
    events =
      case text_attachment(attrs) do
        nil -> events
        {id, name} -> [{:item, reference(:text, {:attachment, id}, name)} | events]
      end

    walk(children, events)
  end

  defp walk_node({_tag, _attrs, children}, events), do: walk(children, events)
  defp walk_node(_node, events), do: events

  defp contextualize(events, source) do
    events
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {{:item, item}, index} ->
        [
          item
          |> Map.put(:source, source)
          |> Map.put(:section, section_before(events, index))
          |> Map.put(:leading_note, note_before(events, index))
          |> Map.put(:trailing_note, note_after(events, index))
        ]

      _event ->
        []
    end)
  end

  defp section_before(events, index) do
    events
    |> Enum.take(index)
    |> Enum.flat_map(fn
      {:text, text} -> [text]
      _event -> []
    end)
    |> Enum.join("\n")
    |> latest_section()
  end

  defp note_before(events, index) do
    previous = previous_item_index(events, index)
    events |> text_between(previous + 1, index) |> take_tail(80)
  end

  defp note_after(events, index) do
    next = next_item_index(events, index)
    events |> text_between(index + 1, next) |> take_head(80)
  end

  defp previous_item_index(events, index) do
    events
    |> Enum.with_index()
    |> Enum.reduce(-1, fn
      {{:item, _item}, item_index}, _acc when item_index < index -> item_index
      _event, acc -> acc
    end)
  end

  defp next_item_index(events, index) do
    events
    |> Enum.with_index()
    |> Enum.find_value(length(events), fn
      {{:item, _item}, item_index} when item_index > index -> item_index
      _event -> nil
    end)
  end

  defp text_between(events, first, last) when last > first do
    events
    |> Enum.slice(first, last - first)
    |> Enum.flat_map(fn
      {:text, text} -> [text]
      _event -> []
    end)
    |> Enum.join(" ")
    |> String.trim()
  end

  defp text_between(_events, _first, _last), do: ""

  defp latest_section(text) do
    case Regex.scan(@section_pattern, text) do
      [] -> nil
      matches -> matches |> List.last() |> Enum.at(1)
    end
  end

  defp take_tail(text, limit) do
    if String.length(text) > limit, do: String.slice(text, -limit, limit), else: text
  end

  defp take_head(text, limit) do
    if String.length(text) > limit, do: String.slice(text, 0, limit), else: text
  end

  defp video_id(attrs, children) do
    [attribute(attrs, "src") | source_srcs(children)]
    |> Enum.find_value(&attachment_id(&1, @video_pattern))
  end

  defp source_srcs(children) do
    Enum.flat_map(children, fn
      {"source", attrs, _nested} -> [attribute(attrs, "src")]
      _child -> []
    end)
  end

  defp text_attachment(attrs) do
    if attribute(attrs, "data-is-tapd-attachment") == "true" do
      case attachment_id(attribute(attrs, "href"), @text_pattern) do
        nil -> nil
        id -> {id, attribute(attrs, "data-name")}
      end
    else
      nil
    end
  end

  defp attachment_id(url, pattern) when is_binary(url) do
    case Regex.run(pattern, url) do
      [_, id] -> id
      _other -> nil
    end
  end

  defp attachment_id(_url, _pattern), do: nil

  defp attribute(attrs, key) when is_list(attrs) do
    Enum.find_value(attrs, fn
      {^key, value} -> value
      _attr -> nil
    end)
  end

  defp reference(declared, locator, name) do
    %{declared: declared, locator: locator, name: name}
  end
end
