defmodule SymphonyElixir.Media.FrameSamplerTest do
  use ExUnit.Case, async: false

  alias SymphonyElixir.Media.FrameSampler

  defmodule FakeSampler do
    def sample(_video_path, directory, prefix) do
      frame = Path.join(directory, prefix <> "-frame.png")
      File.write!(frame, "frame")
      [frame]
    end
  end

  setup do
    previous = Application.get_env(:symphony_elixir, :media_frame_samplers)
    on_exit(fn -> restore(previous) end)
    :ok
  end

  test "returns no frames when no sampler is registered" do
    Application.delete_env(:symphony_elixir, :media_frame_samplers)
    directory = temp_dir()
    assert FrameSampler.sample("video.mp4", directory, "1") == []
  end

  test "uses a registered neutral sampler without knowing its provider" do
    Application.put_env(:symphony_elixir, :media_frame_samplers, [__MODULE__.FakeSampler])
    directory = temp_dir()
    assert FrameSampler.sample("video.mp4", directory, "1") == [Path.join(directory, "1-frame.png")]
  end

  defp temp_dir do
    path = Path.join(System.tmp_dir!(), "frame-sampler-" <> Integer.to_string(System.unique_integer([:positive])))
    File.mkdir_p!(path)
    path
  end

  defp restore(nil), do: Application.delete_env(:symphony_elixir, :media_frame_samplers)
  defp restore(value), do: Application.put_env(:symphony_elixir, :media_frame_samplers, value)
end
