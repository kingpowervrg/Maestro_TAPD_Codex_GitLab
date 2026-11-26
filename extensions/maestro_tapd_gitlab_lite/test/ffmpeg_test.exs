defmodule MaestroTapdGitlabLite.FfmpegTest do
  use ExUnit.Case, async: true

  alias MaestroTapdGitlabLite.Media.Ffmpeg

  test "uses ffmpeg already present on PATH" do
    assert Ffmpeg.ensure(finder: fn "ffmpeg" -> "/usr/bin/ffmpeg" end) == {:ok, "/usr/bin/ffmpeg"}
  end

  test "uses a previously installed extension binary" do
    dir = Path.join(System.tmp_dir!(), "lite-ffmpeg-" <> Integer.to_string(System.unique_integer([:positive])))
    File.mkdir_p!(dir)
    binary = Path.join(dir, "ffmpeg")
    File.write!(binary, "placeholder")
    File.chmod!(binary, 0o755)

    assert Ffmpeg.ensure(finder: fn _name -> nil end, install_dir: dir) == {:ok, binary}
  end

  test "install callback writes into the extension tool directory" do
    dir = Path.join(System.tmp_dir!(), "lite-ffmpeg-install-" <> Integer.to_string(System.unique_integer([:positive])))

    assert {:ok, path} =
             Ffmpeg.ensure(
               finder: fn _name -> nil end,
               install_dir: dir,
               install_fun: fn path ->
                 File.mkdir_p!(Path.dirname(path))
                 File.write!(path, "installed")
                 File.chmod!(path, 0o755)
                 {:ok, path}
               end
             )

    assert path == Path.join(dir, "ffmpeg")
  end
end
