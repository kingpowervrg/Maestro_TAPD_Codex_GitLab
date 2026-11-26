defmodule MaestroTapdGitlabLite.Media.Ffmpeg do
  @moduledoc false

  @download_url "https://johnvansickle.com/ffmpeg/releases/ffmpeg-release-amd64-static.tar.xz"

  @spec ensure(keyword()) :: {:ok, String.t()} | {:error, term()}
  def ensure(opts \\ []) when is_list(opts) do
    cond do
      path = configured_executable(opts) -> {:ok, path}
      path = path_executable(opts) -> {:ok, path}
      path = local_executable(opts) -> {:ok, path}
      true -> install(opts)
    end
  end

  defp configured_executable(opts) do
    case Keyword.get(opts, :executable) do
      path when is_binary(path) and path != "" -> path
      _path -> nil
    end
  end

  defp path_executable(opts) do
    finder = Keyword.get(opts, :finder, &System.find_executable/1)

    case finder.("ffmpeg") do
      path when is_binary(path) and path != "" -> path
      _path -> nil
    end
  end

  defp local_executable(opts) do
    path = binary_path(opts)
    if File.regular?(path) and executable?(path), do: path, else: nil
  end

  defp install(opts) do
    case Keyword.get(opts, :install_fun) do
      fun when is_function(fun, 1) -> fun.(binary_path(opts))
      _fun -> install_static(opts)
    end
  end

  defp install_static(opts) do
    if linux_amd64?() do
      dir = install_dir(opts)
      File.mkdir_p!(dir)

      with :ok <- obtain_archive(dir, opts),
           :ok <- extract(archive_path(dir), dir),
           {:ok, extracted} <- find_extracted(dir),
           :ok <- promote(extracted, binary_path(opts)) do
        {:ok, binary_path(opts)}
      end
    else
      {:error, :unsupported_ffmpeg_platform}
    end
  end

  defp obtain_archive(dir, opts) do
    archive = archive_path(dir)
    partial = archive <> ".partial"

    if File.regular?(archive) and File.stat!(archive).size > 0 do
      :ok
    else
      File.rm(partial)

      with :ok <- download(partial, opts) do
        File.rename(partial, archive)
      end
    end
  end

  defp archive_path(dir), do: Path.join(dir, "ffmpeg-release-amd64-static.tar.xz")

  defp download(archive, opts) do
    downloader = Keyword.get(opts, :downloader, &default_download/2)
    downloader.(@download_url, archive)
  end

  defp default_download(url, archive) do
    case Req.get(url, decode_body: false, into: File.stream!(archive, [:write, :binary]), receive_timeout: 300_000, redirect: true) do
      {:ok, %{status: 200}} -> :ok
      {:ok, %{status: status}} -> {:error, {:ffmpeg_download_failed, status}}
      {:error, reason} -> {:error, {:ffmpeg_download_failed, reason}}
    end
  end

  defp extract(archive, dir) do
    case System.cmd("tar", ["-xJf", archive, "-C", dir], stderr_to_stdout: true) do
      {_output, 0} -> :ok
      {output, status} -> {:error, {:ffmpeg_extract_failed, status, output}}
    end
  end

  defp find_extracted(dir) do
    case Path.wildcard(Path.join(dir, "**/ffmpeg")) |> Enum.find(&File.regular?/1) do
      nil -> {:error, :ffmpeg_binary_missing}
      path -> {:ok, path}
    end
  end

  defp promote(source, destination) do
    File.cp!(source, destination)
    File.chmod!(destination, 0o755)
    :ok
  end

  defp binary_path(opts) do
    Path.join(install_dir(opts), "ffmpeg")
  end

  defp install_dir(opts) do
    Keyword.get(opts, :install_dir, default_install_dir())
  end

  defp default_install_dir do
    priv =
      case :code.priv_dir(:maestro_tapd_gitlab_lite) do
        path when is_list(path) -> List.to_string(path)
        _other -> Path.join(System.tmp_dir!(), "maestro_tapd_gitlab_lite")
      end

    Path.join(priv, "tools/ffmpeg")
  end

  defp executable?(path) do
    case File.stat(path) do
      {:ok, %File.Stat{mode: mode, type: :regular}} -> Bitwise.band(mode, 0o111) != 0
      _stat -> false
    end
  end

  defp linux_amd64? do
    :os.type() == {:unix, :linux} and :erlang.system_info(:system_architecture) |> List.to_string() |> String.contains?("x86_64")
  end
end
