# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "shellwords"
require "tmpdir"

class ClaudeExploreHarness
  REPOSITORY_ROOT = File.expand_path("../..", __dir__)
  INSTALLER = File.join(REPOSITORY_ROOT, "agent-runtimes/claude-explore/install.sh")

  attr_reader :root, :home, :fake_bin, :env, :claude_launcher, :claude_target, :claude_version_env_log

  def initialize(prefix: "claude-explore-test-", telemetry: false)
    @protected_host_paths = []
    @root = Dir.mktmpdir(prefix)
    @home = File.join(root, "home")
    @fake_bin = File.join(root, "fake-bin")
    FileUtils.mkdir_p([home, fake_bin])
    @claude_target = File.join(root, "claude-2.1.224")
    @claude_launcher = File.join(fake_bin, "claude")
    @otel_sender = File.join(root, "otel-sender")
    @claude_version_env_log = File.join(root, "claude-version-environment.log")
    write_executable(claude_target, fake_claude("2.1.224"))
    write_executable(@otel_sender, fake_otel_sender)
    File.symlink(claude_target, claude_launcher)
    %w[git psql].each { |name| write_executable(File.join(fake_bin, name), fake_delegate(name)) }
    @env = {
      "HOME" => home,
      "XDG_DATA_HOME" => File.join(root, "data"),
      "XDG_CONFIG_HOME" => File.join(root, "config"),
      "XDG_RUNTIME_DIR" => File.join(root, "run"),
      "PATH" => "#{fake_bin}:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
      "AGENT_TELEMETRY_DIR" => File.join(root, "telemetry-runs"),
      "AGENT_TELEMETRY" => telemetry ? "1" : "0",
      "FAKE_CLAUDE_LOG" => File.join(root, "claude.log"),
      "FAKE_DELEGATE_LOG" => File.join(root, "delegate.log"),
      "FAKE_SETTINGS_COPY" => File.join(root, "settings.json"),
      "FAKE_MCP_COPY" => File.join(root, "mcp.json"),
      "FAKE_ENV_LOG" => File.join(root, "environment.log"),
      "FAKE_OTEL_SENDER" => @otel_sender,
      "FAKE_VERSION_ENV_LOG" => claude_version_env_log,
      "FAKE_GIT_INJECTION_MARKER" => File.join(root, "git-injection"),
      "FAKE_PSQLRC_MARKER" => File.join(root, "psqlrc-ran"),
      "FAKE_PGPASS_MARKER" => File.join(root, "pgpass-used"),
      "FAKE_PSQL_STDIN_MARKER" => File.join(root, "psql-stdin-used"),
      "FAKE_RM_MARKER" => File.join(root, "hostile-rm-ran")
    }
    FileUtils.mkdir_p(env.fetch("XDG_RUNTIME_DIR"))
  end

  def cleanup
    FileUtils.remove_entry_secure(root) if File.exist?(root)
    @protected_host_paths.each do |path|
      FileUtils.remove_entry_secure(path) if File.exist?(path)
    end
    @protected_host_paths.clear
  end

  def protected_host_directory(prefix = "claude-protected-tools-")
    path = File.realpath(Dir.mktmpdir(prefix, Dir.home))
    File.chmod(0o700, path)
    @protected_host_paths << path
    path
  end

  def protected_host_path_without(*excluded_names)
    destination = protected_host_directory("claude-protected-path-")
    source_directories = [*ENV.fetch("PATH", "").split(File::PATH_SEPARATOR), "/usr/bin", "/bin", "/usr/sbin", "/sbin"].uniq
    source_directories.each do |directory|
      next unless File.directory?(directory)

      Dir.children(directory).sort.each do |name|
        next if excluded_names.include?(name)

        source = File.join(directory, name)
        target = File.join(destination, name)
        next if File.exist?(target) || File.symlink?(target) || !File.file?(source) || !File.executable?(source)

        File.symlink(File.realpath(source), target)
      rescue Errno::ENOENT, Errno::EACCES
        next
      end
    end
    destination
  end

  # Runtime/migration prerequisites need an installed tree, not another test of
  # fresh installation. Every call owns its files; no template/cache is shared.
  # The equivalence regression compares this tree with a real installer result.
  def prepare_installed_fixture
    source = File.join(REPOSITORY_ROOT, "agent-runtimes/claude-explore")
    policy = File.read(File.join(source, "policy.sh"))
    version = policy.match(/^CLAUDE_EXPLORE_RUNTIME_VERSION=(\d+)$/)[1]
    policy_version = policy.match(/^CLAUDE_EXPLORE_POLICY_VERSION=(\d+)$/)[1]
    active = File.join(data_root, "versions", version)
    [active, metadata, installed_launcher, File.join(data_root, "current")].each do |path|
      raise "installed fixture destination is occupied" if File.exist?(path) || File.symlink?(path)
    end
    [File.join(active, "bin"), File.join(active, "lib"), File.dirname(metadata), File.dirname(installed_launcher)].each do |path|
      FileUtils.mkdir_p(path, mode: 0o700)
    end
    executable = %w[bin/ads-claude-explore lib/claude_explore_runtime.sh lib/claude_explore_guard.sh lib/agent_run_usage_collector.rb lib/agent_run_outcomes.sh]
    (executable + %w[lib/agent_run_telemetry.sh lib/agent_run_usage.sh policy.sh]).each do |relative|
      destination = File.join(active, relative)
      FileUtils.cp(File.join(source, relative), destination)
      File.chmod(executable.include?(relative) ? 0o700 : 0o600, destination)
    end
    File.write(metadata, <<~META, mode: "w", perm: 0o600)
      schema_version=1
      runtime_id=claude-explore
      runtime_version=#{version}
      policy_version=#{policy_version}
      claude_launcher_path=#{claude_launcher}
      source_framework_revision=unknown
    META
    current = File.join(data_root, "current")
    File.symlink(active, current)
    File.symlink(File.join(current, "bin/ads-claude-explore"), installed_launcher)
    # macOS records the creator's umask in symlink modes; Linux uses 0777.
    if RbConfig::CONFIG["host_os"].include?("darwin")
      [current, installed_launcher].each { |path| File.lchmod(0o700, path) }
    end
  end

  def install(operation = "install", claude: claude_launcher, extra_env: {})
    install_from(INSTALLER, operation, claude:, extra_env:)
  end

  def install_from(installer, operation = "install", claude: claude_launcher, extra_env: {})
    arguments = ["/bin/sh", installer, operation]
    arguments.concat(["--claude-bin", claude]) if claude
    run(arguments, extra_env: extra_env)
  end

  def runtime(*arguments, extra_env: {}, chdir: REPOSITORY_ROOT)
    run([installed_launcher, *arguments], extra_env: extra_env, chdir: chdir)
  end

  def run(command, extra_env: {}, chdir: REPOSITORY_ROOT)
    Open3.capture3(env.merge(extra_env), *command, chdir: chdir)
  end

  def installed_launcher
    File.join(home, ".local/bin/ads-claude-explore")
  end

  def metadata
    File.join(env.fetch("XDG_CONFIG_HOME"), "agent-development-framework/claude-explore/install.meta")
  end

  def data_root
    File.join(env.fetch("XDG_DATA_HOME"), "agent-development-framework/claude-explore")
  end

  def sessions_root
    stable_root = File.exist?(data_root) ? File.realpath(data_root) : data_root
    File.join(stable_root, "sessions")
  end

  def logged_session_dir
    arguments = read(env.fetch("FAKE_CLAUDE_LOG")).lines(chomp: true)
    settings_index = arguments.index("--settings")
    return unless settings_index && arguments[settings_index + 1]

    File.dirname(arguments[settings_index + 1])
  end

  def telemetry_run_directories
    Dir[File.join(env.fetch("AGENT_TELEMETRY_DIR"), "run-*")].sort
  end

  def telemetry_records
    telemetry_run_directories.filter_map do |directory|
      path = File.join(directory, "run.json")
      JSON.parse(File.binread(path)) if File.file?(path)
    end
  end

  def usage_records
    telemetry_run_directories.filter_map do |directory|
      path = File.join(directory, "usage.json")
      JSON.parse(File.binread(path)) if File.file?(path)
    end
  end

  def current_runtime
    File.realpath(File.join(data_root, "current"))
  end

  def replace_claude(version: "2.1.225")
    replacement = File.join(root, "claude-#{version}")
    write_executable(replacement, fake_claude(version))
    FileUtils.rm(claude_launcher)
    File.symlink(replacement, claude_launcher)
    replacement
  end

  def runtime_source_path(name)
    File.join(current_runtime, "lib", name)
  end

  def copy_runtime_source(version: nil, fail_metadata_activation: false)
    source = File.join(REPOSITORY_ROOT, "agent-runtimes", "claude-explore")
    destination = File.join(root, "source-#{version || "copy"}")
    FileUtils.cp_r(source, destination, preserve: true)
    if version
      policy = File.join(destination, "policy.sh")
      contents = File.read(policy).sub(/CLAUDE_EXPLORE_RUNTIME_VERSION=\d+/, "CLAUDE_EXPLORE_RUNTIME_VERSION=#{version}")
      File.write(policy, contents)
      File.chmod(0o600, policy)
    end
    if fail_metadata_activation
      installer = File.join(destination, "lib/claude_explore_installer.sh")
      contents = File.read(installer).sub(
        'move_to_empty "$STAGED_METADATA" "$METADATA_FILE" "$STAGED_METADATA_ID" || activation_fail "cannot activate installation metadata"',
        'false || activation_fail "injected metadata activation failure"'
      )
      File.write(installer, contents)
      File.chmod(0o700, installer)
    end
    destination
  end

  # Instrument only a disposable copy. Logs contain fixed query categories, never
  # paths, arguments, metadata values or environment contents. Native delegates
  # exec the real tools with the original argv; alternate syntax is a format fixture.
  def instrument_metadata_tools(directory, platform: nil)
    log = File.join(root, "metadata-counts.log")
    Dir[File.join(directory, "{bin,lib}", "*"), File.join(directory, "install.sh")].each do |path|
      next unless File.file?(path)

      contents = File.read(path)
      next unless contents.include?("file_mode()")

      family = File.basename(path)
      delegate = File.join(root, "metadata-delegates", family)
      stat = "#{delegate}-stat"
      uname = "#{delegate}-uname"
      id = "#{delegate}-id"
      write_executable(stat, <<~SH)
        #!/bin/sh
        [ "$#" -eq 3 ] || exit 97
        case "$1:$2" in
          -f:%Lp) category=bsd-mode ;;
          -f:%u) category=bsd-uid ;;
          -c:%a) category=gnu-mode ;;
          -c:%u) category=gnu-uid ;;
          -f:%d:%i:%u:%Lp) category=bsd-identity ;;
          -c:%d:%i:%u:%a) category=gnu-identity ;;
          *) exit 97 ;;
        esac
        printf '%s\\n' "#{family}:stat:$category" >> #{Shellwords.escape(log)}
        #{metadata_format_translation(platform)}
        exec /usr/bin/stat "$@"
      SH
      write_executable(uname, <<~SH)
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = -s ] || exit 97
        printf '%s\\n' '#{family}:platform' >> #{Shellwords.escape(log)}
        #{platform ? "printf '%s\\n' #{Shellwords.escape(platform)}" : 'exec /usr/bin/uname "$@"'}
      SH
      write_executable(id, <<~SH)
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = -u ] || exit 97
        printf '%s\\n' '#{family}:id' >> #{Shellwords.escape(log)}
        exec /usr/bin/id "$@"
      SH
      {"stat" => stat, "uname" => uname, "id" => id}.each do |tool, replacement|
        contents = contents.gsub("/usr/bin/#{tool}", Shellwords.escape(replacement))
        contents = contents.gsub(/(?<![\w\/-])#{tool} (?=[-"'])/, "#{Shellwords.escape(replacement)} ")
      end
      contents = contents.gsub(/file_(mode|uid)\(\) \{/) do |definition|
        "#{definition} printf '%s\\n' '#{family}:query:#{$1}' >> #{Shellwords.escape(log)};"
      end
      File.write(path, contents)
    end
    log
  end

  def metadata_counts(log)
    read(log).lines(chomp: true).tally
  end

  def replace_installed_runtime_text(file, before, after)
    path = File.join(current_runtime, file)
    contents = File.read(path)
    raise "test replacement was not found" unless contents.include?(before)

    File.write(path, contents.sub(before, after))
    File.chmod(0o700, path)
  end

  def replace_claude_with_signal_runtime
    replacement = File.join(root, "claude-signal-runtime")
    script = <<~RUBY
      #!#{RbConfig.ruby}
      if ARGV.first == "--version"
        puts "Claude Code 2.1.224"
        exit 0
      end
      File.write(ENV.fetch("FAKE_STARTED"), "started\n")
      Signal.trap("INT") { exit 130 }
      Signal.trap("TERM") { exit 143 }
      sleep
    RUBY
    write_executable(replacement, script)
    FileUtils.rm(claude_launcher)
    File.symlink(replacement, claude_launcher)
    replacement
  end

  def write_executable(path, contents)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, contents)
    File.chmod(0o700, path)
  end

  def read(path)
    File.exist?(path) ? File.read(path) : ""
  end

  private

  # Only alternate-platform fixtures translate known formats. Both formats still
  # obtain fresh native lstat results, including symlink identity and ownership.
  def metadata_format_translation(platform)
    return "" unless platform

    flag, mode, identity = RbConfig::CONFIG["host_os"].include?("darwin") ? ["-f", "%Lp", "%d:%i:%u:%Lp"] : ["-c", "%a", "%d:%i:%u:%a"]
    <<~SH
      case "$category" in
        *-mode) set -- #{flag} '#{mode}' "$3" ;;
        *-uid) set -- #{flag} '%u' "$3" ;;
        *-identity) set -- #{flag} '#{identity}' "$3" ;;
      esac
    SH
  end

  def fake_claude(default_version)
    <<~SH
      #!/bin/sh
      if [ "${1:-}" = "--version" ]; then
        /usr/bin/env > "$FAKE_VERSION_ENV_LOG"
        echo "Claude Code ${FAKE_CLAUDE_VERSION:-#{default_version}}"
        exit "${FAKE_VERSION_EXIT:-0}"
      fi
      : > "$FAKE_CLAUDE_LOG"
      previous=
      for argument in "$@"; do
        printf '%s\n' "$argument" >> "$FAKE_CLAUDE_LOG"
        if [ "$previous" = settings ]; then /bin/cp "$argument" "$FAKE_SETTINGS_COPY"; fi
        if [ "$previous" = mcp ]; then /bin/cp "$argument" "$FAKE_MCP_COPY"; fi
        previous=
        [ "$argument" = --settings ] && previous=settings
        [ "$argument" = --mcp-config ] && previous=mcp
      done
      /usr/bin/env > "$FAKE_ENV_LOG"
      if [ -n "${FAKE_CLAUDE_OTLP_JSON:-}" ]; then
        "$FAKE_OTEL_SENDER" "$OTEL_EXPORTER_OTLP_LOGS_ENDPOINT" "$OTEL_EXPORTER_OTLP_LOGS_HEADERS" "$FAKE_CLAUDE_OTLP_JSON" || exit 90
      fi
      if [ -n "${FAKE_CREATE_OUTCOME_TOOL_DIR:-}" ]; then
        /bin/mkdir -p "$FAKE_CREATE_OUTCOME_TOOL_DIR"
        printf '#!/bin/sh\nexit 97\n' > "$FAKE_CREATE_OUTCOME_TOOL_DIR/gh"
        printf '#!/bin/sh\nexit 98\n' > "$FAKE_CREATE_OUTCOME_TOOL_DIR/ruby"
        /bin/chmod 700 "$FAKE_CREATE_OUTCOME_TOOL_DIR/gh" "$FAKE_CREATE_OUTCOME_TOOL_DIR/ruby"
      fi
      case "${FAKE_CLAUDE_GIT_ACTION:-}" in
        untracked) printf 'created by fake Claude\n' > child-untracked.txt ;;
        commit)
          printf 'created by fake Claude\n' > child-commit.txt
          git add child-commit.txt && git commit -q -m 'Fake Claude commit' || exit 91
          ;;
      esac
      case "${FAKE_INNER_SCENARIO:-}" in
        blocked) "$FAKE_COMMAND" ; exit $? ;;
        git-allowed) git status ; exit $? ;;
        git-env) GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.status GIT_CONFIG_VALUE_0='!marker-command' git status ; exit $? ;;
        git-push) git push origin main ; exit $? ;;
        psql-db) psql -d mydb ; exit $? ;;
        psql-command) psql -d mydb -c 'select 1' ; exit $? ;;
        psql-meta) psql -d mydb -c '\\connect postgresql://remote.example/db' ; exit $? ;;
        psql-file) psql -d mydb -f commands.sql ; exit $? ;;
        psql-stdin) printf '\\connect postgresql://remote.example/db\n' | psql -d mydb ; exit $? ;;
        psql-env) PGHOST=remote.example psql ; exit $? ;;
        psql-query) psql 'postgresql://localhost/db?host=remote.example' ; exit $? ;;
      esac
      if [ "${FAKE_WAIT:-}" = 1 ]; then
        trap 'exit 130' INT
        trap 'exit 143' TERM
        : > "$FAKE_STARTED"
        while :; do sleep 1; done
      fi
      [ -z "${FAKE_WORKLOAD_STDERR_MARKER:-}" ] || printf '%s\n' "$FAKE_WORKLOAD_STDERR_MARKER" >&2
      exit "${FAKE_CLAUDE_EXIT:-0}"
    SH
  end

  def fake_delegate(name)
    <<~SH
      #!/bin/sh
      if [ "#{name}" = git ] && [ "${GIT_CONFIG_COUNT-unset}" != unset ]; then
        : > "$FAKE_GIT_INJECTION_MARKER"
      fi
      if [ "#{name}" = psql ]; then
        case " $* " in *" -X "*) ;; *) [ -z "${FAKE_PSQLRC_MARKER:-}" ] || : > "$FAKE_PSQLRC_MARKER" ;; esac
        if [ -z "${PGPASSFILE:-}" ] || [ "$PGPASSFILE" = "$HOME/.pgpass" ]; then
          [ -z "${FAKE_PGPASS_MARKER:-}" ] || : > "$FAKE_PGPASS_MARKER"
        fi
        if IFS= read -r ignored; then [ -z "${FAKE_PSQL_STDIN_MARKER:-}" ] || : > "$FAKE_PSQL_STDIN_MARKER"; fi
      fi
      printf '#{name}' >> "$FAKE_DELEGATE_LOG"
      for argument in "$@"; do printf ' <%s>' "$argument" >> "$FAKE_DELEGATE_LOG"; done
      printf ' PGHOST=%s GIT_CONFIG_COUNT=%s GIT_CONFIG_KEY_0=%s GIT_CONFIG_VALUE_0=%s PGPASSFILE=%s\n' \
        "${PGHOST-unset}" "${GIT_CONFIG_COUNT-unset}" "${GIT_CONFIG_KEY_0-unset}" "${GIT_CONFIG_VALUE_0-unset}" "${PGPASSFILE-unset}" >> "$FAKE_DELEGATE_LOG"
      exit 0
    SH
  end

  def fake_otel_sender
    <<~RUBY
      #!#{RbConfig.ruby}
      require "socket"
      require "uri"
      endpoint, header, body = ARGV
      uri = URI(endpoint)
      name, value = header.split("=", 2)
      socket = TCPSocket.new(uri.host, uri.port)
      socket.write("POST \#{uri.path} HTTP/1.1\r\nHost: \#{uri.host}\r\nContent-Type: application/json\r\nContent-Length: \#{body.bytesize}\r\n\#{name}: \#{value}\r\nConnection: close\r\n\r\n\#{body}")
      response = socket.read
      socket.close
      exit(response.include?("200 OK") ? 0 : 1)
    RUBY
  end
end
