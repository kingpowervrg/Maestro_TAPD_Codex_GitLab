defmodule SymphonyElixir.Media.FrameSampler do
  @moduledoc false

  @spec sample(Path.t(), Path.t(), String.t()) :: [Path.t()]
  def sample(video_path, directory, prefix)
      when is_binary(video_path) and is_binary(directory) and is_binary(prefix) do
    :symphony_elixir
    |> Application.get_env(:media_frame_samplers, [])
    |> List.wrap()
    |> Enum.find_value([], fn module ->
      case module.sample(video_path, directory, prefix) do
        frames when is_list(frames) and frames != [] -> frames
        _frames -> nil
      end
    end)
  end
end
