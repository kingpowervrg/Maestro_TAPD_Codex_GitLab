defmodule MaestroTapdGitlabLite.Media.FrameSampler do
  @moduledoc false

  alias MaestroTapdGitlabLite.Media.Ffmpeg

  @spec sample(String.t(), String.t(), String.t()) :: [String.t()]
  def sample(video_path, directory, prefix) when is_binary(video_path) and is_binary(directory) and is_binary(prefix) do
    case Ffmpeg.ensure() do
      {:ok, ffmpeg} -> extract_frames(ffmpeg, video_path, directory, prefix)
      {:error, _reason} -> []
    end
  end

  defp extract_frames(ffmpeg, video_path, directory, prefix) do
    File.mkdir_p!(directory)
    output = Path.join(directory, prefix <> "-frame-%02d.png")
    System.cmd(ffmpeg, ["-y", "-i", video_path, "-vf", "fps=1", "-frames:v", "4", output], stderr_to_stdout: true)
    directory |> Path.join(prefix <> "-frame-*.png") |> Path.wildcard() |> Enum.sort()
  end
end
