# Linux 版 Gowin (x86_64) を container で走らせる argv。
# Mac は Apple container (`container run --arch amd64 --rosetta`)、Linux は docker か podman。
# USB は渡さない (板に触るものはホストで動かす)。
#
# volume gowin (/opt/gowin) に Gowin を入れる (tools/chromatic/container/install.sh)。ライセンスは
# GOWIN_LICENSE=<.lic の path> の dir を読み取り専用で /opt/gowin-license に載せる
# (License Server なら GOWIN_LICENSE_SERVER=<port>@<host>)。
# ライセンスがホストの MAC に紐づく場合は GOWIN_MAC=<aa:bb:...> で container の MAC を固定する
# (docker / podman は --mac-address。Apple container で固定できるかは未確認、C0 で確かめる)。
require "etc"

module ChromaticContainer
  class Error < StandardError; end

  IMAGE = "r2p2-gowin".freeze
  VOLUME = "gowin".freeze
  GOWIN_DIR = "/opt/gowin".freeze
  LICENSE_DIR = "/opt/gowin-license".freeze

  module_function

  def runtime(env: ENV, platform: RUBY_PLATFORM)
    return env["CHROMATIC_CONTAINER"] if env["CHROMATIC_CONTAINER"] && !env["CHROMATIC_CONTAINER"].empty?
    platform.include?("darwin") ? "container" : "docker"
  end

  # tool (gw_sh など、/opt/gowin/IDE/bin の名前) を workdir を /work に載せて走らせる
  def run_argv(tool, args, workdir:, env: ENV, platform: RUBY_PLATFORM)
    rt = runtime(env: env, platform: platform)
    argv = [rt, "run", "--rm"]
    argv += mac_args(rt, env)
    argv += resource_args(rt, env)
    argv += ["-v", "#{env['GOWIN_VOLUME'] || VOLUME}:#{GOWIN_DIR}", "-v", "#{workdir}:/work", "-w", "/work"]
    if (lic = env["GOWIN_LICENSE"]) && !lic.empty?
      lic = File.expand_path(lic) # Apple container は file 1 つを載せられないので dir ごと載せる
      argv += ["-v", "#{File.dirname(lic)}:#{LICENSE_DIR}:ro", "-e", "GOWIN_LICENSE_FILE=#{LICENSE_DIR}/#{File.basename(lic)}"]
    end
    argv += ["-e", "GOWIN_LICENSE_SERVER=#{env['GOWIN_LICENSE_SERVER']}"] if env["GOWIN_LICENSE_SERVER"] # <port>@<host>
    argv << (env["GOWIN_IMAGE"] || IMAGE)
    argv += ["gowin-run", tool, *args] # image の入口 (Dockerfile)。ライセンスの設定を書いてから tool を exec する
    argv
  end

  def mac_args(rt, env)
    mac = env["GOWIN_MAC"]
    return [] unless mac && !mac.empty?
    raise Error, "GOWIN_MAC=#{mac} is not aa:bb:cc:dd:ee:ff" unless mac.match?(/\A\h\h(:\h\h){5}\z/)
    ["--mac-address", mac] # docker / podman。Apple container の flag 名は未確認 (C0)
  end

  def resource_args(rt, env)
    mem = env["GOWIN_MEM"] || "8G"
    cpus = env["GOWIN_CPUS"] || Etc.nprocessors.to_s # 既定はホストの CPU の数
    if rt == "container"
      ["--arch", "amd64", "--rosetta", "-m", mem, "-c", cpus]
    else
      ["--platform", "linux/amd64", "--memory", mem.sub(/G\z/, "g"), "--cpus", cpus]
    end
  end

  # 配布物 (tgz) を volume に展開する。IDE/bin/gw_sh があれば成功
  def install_argv(installer_dir, tgz, env: ENV, platform: RUBY_PLATFORM)
    rt = runtime(env: env, platform: platform)
    script = "tar -xzf /inst/#{tgz} -C #{GOWIN_DIR} && test -x #{GOWIN_DIR}/IDE/bin/gw_sh && du -sh #{GOWIN_DIR}"
    [rt, "run", "--rm", *resource_args(rt, env), "-v", "#{env['GOWIN_VOLUME'] || VOLUME}:#{GOWIN_DIR}",
     "-v", "#{installer_dir}:/inst:ro", "--entrypoint", "sh", env["GOWIN_IMAGE"] || IMAGE, "-c", script]
  end

  def build_argv(env: ENV, platform: RUBY_PLATFORM, dir:)
    rt = runtime(env: env, platform: platform)
    rt == "container" ? [rt, "build", "--arch", "amd64", "-t", IMAGE, dir] : [rt, "build", "--platform", "linux/amd64", "-t", IMAGE, dir]
  end
end
