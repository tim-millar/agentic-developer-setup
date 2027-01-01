# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

class LauncherHarness
  REPOSITORY_ROOT = File.expand_path("../..", __dir__)
  BASELINE_LAUNCHER = File.join(REPOSITORY_ROOT, "baseline", "scripts", "run_codex.sh")
  TELEMETRY_HELPER = File.join(REPOSITORY_ROOT, "baseline", "scripts", "agent_run_telemetry.sh")
  USAGE_HELPER = File.join(REPOSITORY_ROOT, "baseline", "scripts", "agent_run_usage.sh")
  USAGE_COLLECTOR = File.join(REPOSITORY_ROOT, "baseline", "scripts", "agent_run_usage_collector.rb")
  OWNER = "example-owner"
  REPOSITORY = "example-repository"
  APP_ID = "12345"
  INSTALLATION_ID = "67890"
  INSTALLATION_TOKEN = "synthetic-installation-token-canary"
  RENEWED_INSTALLATION_TOKEN = "synthetic-renewed-installation-token-canary"
  PRIVATE_KEY_CONTENT = "SYNTHETIC PRIVATE KEY CANARY - NOT A REAL KEY\n"
  APP_SLUG = "synthetic-launcher-app"
  TOKEN_EXPIRY = "2030-01-02T03:04:05Z"
  ALLOW_LOGIN_SHELL_CONFIG = "allow_login_shell=false"
  USE_SHELL_PROFILE_CONFIG = "shell_environment_policy.experimental_use_profile=false"
  BASH_DIRECTORY = ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).find do |directory|
    File.executable?(File.join(directory, "bash"))
  end || "/bin"

  # standard:disable Style/RedundantStructKeywordInit
  Result = Struct.new(:stdout, :stderr, :status, keyword_init: true)
  # standard:enable Style/RedundantStructKeywordInit

  attr_reader :root, :repository, :home, :tmpdir, :launcher, :prompt_file,
    :extra_prompt_file, :event_log, :codex_log, :started_marker,
    :signal_log, :key_file, :app_json, :token_json, :repository_json,
    :issue_json, :renewal_control_dir, :token_sequence_json,
    :token_attempt_file, :helper_clock_file, :codex_version_env_log,
    :codex_version_stdin_log

  def initialize(telemetry: false)
    @protected_host_paths = []
    @root = File.realpath(Dir.mktmpdir("launcher-test-"))
    @repository = File.join(root, "adopted-repository")
    @home = File.join(root, "home")
    @tmpdir = File.join(root, "tmp")
    @fake_bin = File.join(root, "fake-bin")
    @event_log = File.join(root, "events.log")
    @codex_log = File.join(root, "codex.jsonl")
    @started_marker = File.join(root, "codex.started")
    @signal_log = File.join(root, "signals.log")
    @app_json = File.join(root, "app.json")
    @token_json = File.join(root, "token.json")
    @repository_json = File.join(root, "repository.json")
    @issue_json = File.join(root, "issue.json")
    @key_file = File.join(root, "synthetic-key.pem")
    @renewal_control_dir = File.join(root, "renewal-control")
    @token_sequence_json = File.join(root, "token-sequence.json")
    @token_attempt_file = File.join(root, "token-attempts")
    @helper_clock_file = File.join(root, "helper-clock")
    @codex_version_env_log = File.join(root, "codex-version-environment.json")
    @codex_version_stdin_log = File.join(root, "codex-version-stdin")
    @codex_version_failure_marker = File.join(root, "codex-version-failure")
    @codex_version_hang_marker = File.join(root, "codex-version-hang")
    @codex_version_stream_marker = File.join(root, "codex-version-stream")
    @codex_version_output = File.join(root, "codex-version-output")
    @codex_version_probe_pid_file = File.join(root, "codex-version-probe.pid")
    @codex_version_read_stdin_marker = File.join(root, "codex-version-read-stdin")
    @telemetry_root = File.join(root, "telemetry-runs")
    @telemetry_enabled = telemetry
    @synthetic_clock_file = File.join(root, "synthetic-clock")
    File.write(@synthetic_clock_file, Time.now.to_i.to_s)
    File.binwrite(@codex_version_output, "codex-cli 1.2.3\n")

    [repository, home, tmpdir, @fake_bin, renewal_control_dir].each { |path| FileUtils.mkdir_p(path) }
    build_fakes
    build_api_fixtures
    build_repository
  end

  def close
    FileUtils.remove_entry_secure(root) if root && File.exist?(root)
    @protected_host_paths.each do |path|
      FileUtils.remove_entry_secure(path) if File.exist?(path)
    end
    @protected_host_paths.clear
  end

  def protected_host_directory(prefix = "launcher-protected-tools-")
    path = File.realpath(Dir.mktmpdir(prefix, Dir.home))
    File.chmod(0o700, path)
    @protected_host_paths << path
    path
  end

  def protected_host_path_without(*excluded_names)
    destination = protected_host_directory("launcher-protected-path-")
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

  def base_env
    launcher_path = [@fake_bin, BASH_DIRECTORY, "/usr/bin", "/bin"].uniq.join(File::PATH_SEPARATOR)
    {
      "PATH" => launcher_path,
      "HOME" => home,
      "XDG_CONFIG_HOME" => File.join(home, ".config"),
      "TMPDIR" => tmpdir,
      "GIT_CONFIG_NOSYSTEM" => "1",
      "GIT_TERMINAL_PROMPT" => "0",
      "EXPECTED_OWNER" => OWNER,
      "EXPECTED_REPO" => REPOSITORY,
      "CODEX_BIN" => File.join(@fake_bin, "codex"),
      "AGENT_TELEMETRY_DIR" => @telemetry_root,
      "AGENT_TELEMETRY" => @telemetry_enabled ? "1" : "0",
      "GITHUB_ACCESS_MODE" => "disabled",
      "AGENT_NAME" => "test-agent",
      "AGENT_GIT_MODE" => "developer-author",
      "DEVELOPER_NAME" => "Test Developer",
      "DEVELOPER_EMAIL" => "developer@example.test",
      "FAKE_EVENT_LOG" => event_log,
      "FAKE_CODEX_LOG" => codex_log,
      "FAKE_CODEX_STARTED" => started_marker,
      "FAKE_CODEX_RELEASE" => codex_release_marker,
      "FAKE_SIGNAL_LOG" => signal_log,
      "FAKE_APP_JSON" => app_json,
      "FAKE_TOKEN_JSON" => token_json,
      "FAKE_REPOSITORY_JSON" => repository_json,
      "FAKE_ISSUE_JSON" => issue_json,
      "FAKE_EXPECTED_OWNER" => OWNER,
      "FAKE_EXPECTED_REPO" => REPOSITORY,
      "FAKE_EXPECTED_INSTALLATION_ID" => INSTALLATION_ID,
      "FAKE_EXPECTED_LAUNCHER_PATH" => launcher_path,
      "FAKE_KEY_VALID" => "1",
      "LANG" => "C.UTF-8"
    }
  end

  def app_env
    base_env.merge(
      "GITHUB_ACCESS_MODE" => "app",
      "GITHUB_APP_ID" => APP_ID,
      "GITHUB_APP_INSTALLATION_ID" => INSTALLATION_ID,
      "GITHUB_APP_PRIVATE_KEY_PATH" => key_file,
      "FAKE_CURL_MODE" => "app"
    )
  end

  def renewable_app_env
    app_env.merge(
      "AGENT_LAUNCHER_TEST_MODE" => "1",
      "FAKE_RENEWAL_CONTROL_DIR" => renewal_control_dir,
      "FAKE_TOKEN_SEQUENCE_JSON" => token_sequence_json,
      "FAKE_TOKEN_ATTEMPT_FILE" => token_attempt_file,
      "FAKE_LAUNCHER_CLOCK" => @synthetic_clock_file
    )
  end

  def run(*arguments, env: {}, chdir: root, stdin_data: "")
    stdout, stderr, status = Open3.capture3(
      base_env.merge(env),
      launcher,
      *arguments,
      chdir: chdir,
      stdin_data: stdin_data,
      unsetenv_others: true
    )
    Result.new(stdout: stdout, stderr: stderr, status: status)
  end

  def run_with_bash(interpreter, *arguments, env: {}, chdir: root, stdin_data: "")
    stdout, stderr, status = Open3.capture3(
      base_env.merge(env),
      interpreter,
      launcher,
      *arguments,
      chdir: chdir,
      stdin_data: stdin_data,
      unsetenv_others: true
    )
    Result.new(stdout: stdout, stderr: stderr, status: status)
  end

  def run_app(*arguments, env: {}, chdir: root)
    run(*arguments, env: app_env.merge(env), chdir: chdir)
  end

  def spawn(*arguments, env: {})
    Open3.popen3(
      base_env.merge(env),
      launcher,
      *arguments,
      chdir: root,
      unsetenv_others: true
    )
  end

  def write_repository_file(path, contents)
    absolute = File.join(repository, path)
    FileUtils.mkdir_p(File.dirname(absolute))
    File.write(absolute, contents)
    absolute
  end

  def remove_repository_file(path)
    FileUtils.rm_f(File.join(repository, path))
  end

  def commit_all(message = "Update fixture")
    git("add", "--all")
    git("commit", "-q", "-m", message)
  end

  def repository_git(*arguments)
    git(*arguments)
  end

  def set_origin(url)
    git("remote", "set-url", "origin", url)
  end

  def remove_origin
    git("remote", "remove", "origin")
  end

  def codex_invocations
    return [] unless File.exist?(codex_log)

    File.readlines(codex_log, chomp: true).reject(&:empty?).map { |line| JSON.parse(line) }
  end

  def telemetry_run_directories
    Dir[File.join(@telemetry_root, "run-*")].sort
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

  def invocation
    codex_invocations.fetch(0)
  end

  def events
    return [] unless File.exist?(event_log)

    File.readlines(event_log, chomp: true)
  end

  def signals
    return [] unless File.exist?(signal_log)

    File.readlines(signal_log, chomp: true)
  end

  def launcher_temporary_paths
    Dir[File.join(tmpdir, "codex.{credentials,gh,askpass,host-env,outcome-credentials}.*")] +
      Dir[File.join(tmpdir, "agent-outcomes.*")]
  end

  def inherited_path
    base_env.fetch("PATH")
  end

  def path_config(path = inherited_path)
    escaped = path
      .gsub("\\") { "\\\\" }
      .gsub('"') { '\\"' }
      .gsub(/[\x01-\x07\x0b\x0e-\x1f\x7f]/) { |character| format("\\u%04x", character.ord) }
      .gsub("\b") { "\\b" }
      .gsub("\t") { "\\t" }
      .gsub("\n") { "\\n" }
      .gsub("\f") { "\\f" }
      .gsub("\r") { "\\r" }
    %(shell_environment_policy.set.PATH="#{escaped}")
  end

  def expected_codex_args(*arguments, path: inherited_path)
    [*launcher_policy_args(path), *arguments]
  end

  def launcher_policy_args(path = inherited_path)
    [
      "-c", ALLOW_LOGIN_SHELL_CONFIG,
      "-c", USE_SHELL_PROFILE_CONFIG,
      "-c", path_config(path)
    ]
  end

  def write_host_env_hook(contents)
    write_repository_file("scripts/agent_host_env.sh", contents)
  end

  def debug_prompt_paths
    Dir[File.join(tmpdir, "codex.prompt.*")]
  end

  def write_json(path, value)
    File.write(path, JSON.generate(value))
  end

  def configure_token_sequence(*entries)
    write_json(token_sequence_json, entries)
  end

  def token_response(token, expires_at: TOKEN_EXPIRY)
    {"token" => token, "expires_at" => expires_at}
  end

  def renewal_failure
    {"failure" => true}
  end

  def renewal_timeout
    {"failure" => "timeout"}
  end

  def blocked_token_response(token)
    token_response(token).merge("wait" => true)
  end

  def token_attempt_started?(ordinal)
    File.exist?(File.join(renewal_control_dir, "token-attempt-#{ordinal}.started"))
  end

  def release_token_attempt(ordinal)
    File.write(File.join(renewal_control_dir, "token-attempt-#{ordinal}.release"), "release\n")
  end

  def fail_next_metadata_publication
    File.write(File.join(renewal_control_dir, "fail-metadata-publication"), "fail\n")
  end

  def remove_renewal_wait_executable
    FileUtils.rm_f(File.join(@fake_bin, "launcher-test-sleep"))
  end

  def release_renewal_wait(ordinal)
    File.write(File.join(renewal_control_dir, "release-#{ordinal}"), "release\n")
  end

  def renewal_wait_started?(ordinal)
    File.exist?(File.join(renewal_control_dir, "wait-#{ordinal}.started"))
  end

  def renewal_wait_pid(ordinal)
    path = File.join(renewal_control_dir, "wait-#{ordinal}.pid")
    marker_pid(path)
  end

  def renewal_attempt_pid(ordinal)
    marker_pid(File.join(renewal_control_dir, "renewal-attempt-#{ordinal}.pid"))
  end

  def token_request_pid(ordinal)
    marker_pid(File.join(renewal_control_dir, "token-attempt-#{ordinal}.started"))
  end

  def renewal_gate_pid(transition, ordinal = 1)
    marker_pid(File.join(renewal_control_dir, "gate-#{transition}-#{ordinal}.started"))
  end

  def renewal_worker_pid(credential_dir)
    marker_pid(File.join(credential_dir, "renewal-worker.pid"))
  end

  def fake_codex_pid
    marker_pid(started_marker)
  end

  def process_alive?(pid)
    return false unless pid

    Process.kill(0, pid)
    true
  rescue Errno::ESRCH
    false
  end

  def lifecycle_diagnostics(launcher_pid:, credential_dir:)
    process_pids = {
      launcher: launcher_pid,
      fake_codex: fake_codex_pid,
      worker: renewal_worker_pid(credential_dir),
      cadence_wait: latest_marker_pid("wait-*.pid"),
      renewal_child: latest_marker_pid("renewal-attempt-*.pid")
    }
    process_pids.map do |name, pid|
      "#{name}_pid=#{pid || "none"} #{name}_alive=#{process_alive?(pid)}"
    end.join(" ")
  end

  def enable_renewal_gate(transition, ordinal = 1)
    File.write(File.join(renewal_control_dir, "gate-#{transition}.enabled"), "enabled\n")
    File.write(File.join(renewal_control_dir, "gate-#{transition}-#{ordinal}.enabled"), "enabled\n")
  end

  def renewal_gate_started?(transition, ordinal = 1)
    File.exist?(File.join(renewal_control_dir, "gate-#{transition}-#{ordinal}.started"))
  end

  def release_renewal_gate(transition, ordinal = 1)
    File.write(File.join(renewal_control_dir, "gate-#{transition}-#{ordinal}.release"), "release\n")
  end

  def token_attempts
    File.exist?(token_attempt_file) ? Integer(File.read(token_attempt_file), 10) : 0
  end

  def advance_clock(seconds)
    File.write(@synthetic_clock_file, (synthetic_epoch + seconds).to_s)
  end

  def synthetic_epoch
    Integer(File.read(@synthetic_clock_file), 10)
  end

  def release_codex
    File.write(File.join(root, "codex.release"), "release\n")
  end

  def fail_codex_version
    File.write(@codex_version_failure_marker, "fail\n")
  end

  def hang_codex_version
    File.write(@codex_version_hang_marker, "hang\n")
  end

  def stream_codex_version
    File.write(@codex_version_stream_marker, "stream\n")
  end

  def set_codex_version_output(output)
    File.binwrite(@codex_version_output, output)
  end

  def make_codex_version_read_stdin
    File.write(@codex_version_read_stdin_marker, "read\n")
  end

  def codex_version_probed?
    File.exist?(codex_version_env_log)
  end

  def codex_version_probe_pid
    marker_pid(@codex_version_probe_pid_file)
  end

  def codex_version_probe_temporary_paths
    Dir[File.join(tmpdir, "codex.version.*")]
  end

  def override_telemetry_clock(name, fail_on:)
    raise ArgumentError, "unsupported telemetry clock" unless %w[timestamp epoch].include?(name)

    counter = "#{helper_clock_file}-#{name}"
    success = if name == "timestamp"
      "/usr/bin/printf '2026-09-13T12:00:%02d.000Z' \"$count\""
    else
      "/usr/bin/printf '%s' \"$((100 + count))\""
    end
    append_telemetry_helper(<<~BASH)
      agent_telemetry_#{name}() {
        local count=0
        if [[ -f #{counter.dump} ]]; then count=$(/bin/cat #{counter.dump} 2>/dev/null || /usr/bin/printf '0'); fi
        count=$((count + 1))
        /usr/bin/printf '%s' "$count" > #{counter.dump}
        [[ "$count" -ne #{Integer(fail_on)} ]] || return 1
        #{success}
      }
    BASH
  end

  def fail_telemetry_clock_from(name, failure_call:)
    raise ArgumentError, "unsupported telemetry clock" unless %w[timestamp epoch].include?(name)

    counter = "#{helper_clock_file}-#{name}"
    success = if name == "timestamp"
      "/usr/bin/printf '2026-09-13T12:00:%02d.000Z' \"$count\""
    else
      "/usr/bin/printf '%s' \"$((100 + count))\""
    end
    append_telemetry_helper(<<~BASH)
      agent_telemetry_#{name}() {
        local count=0
        if [[ -f #{counter.dump} ]]; then count=$(/bin/cat #{counter.dump} 2>/dev/null || /usr/bin/printf '0'); fi
        count=$((count + 1))
        /usr/bin/printf '%s' "$count" > #{counter.dump}
        [[ "$count" -lt #{Integer(failure_call)} ]] || return 1
        #{success}
      }
    BASH
  end

  def fail_telemetry_randomness
    append_telemetry_helper("agent_telemetry_random_hex() { return 1; }\n")
  end

  def append_telemetry_helper(contents)
    path = File.join(repository, "scripts", "agent_run_telemetry.sh")
    File.open(path, "a") { |file| file.write(contents) }
  end

  def replace_launcher_text(before, after)
    contents = File.read(launcher)
    raise "test replacement was not found" unless contents.include?(before)

    File.write(launcher, contents.sub(before, after))
    File.chmod(0o755, launcher)
  end

  def codex_release_marker
    File.join(root, "codex.release")
  end

  def run_generated_helper(path, *arguments, env: {})
    stdout, stderr, status = Open3.capture3(
      {
        "PATH" => [@fake_bin, BASH_DIRECTORY, "/usr/bin", "/bin"].uniq.join(File::PATH_SEPARATOR),
        "FAKE_LAUNCHER_CLOCK" => @synthetic_clock_file
      }.merge(env),
      path,
      *arguments,
      unsetenv_others: true
    )
    Result.new(stdout: stdout, stderr: stderr, status: status)
  end

  def default_prompt
    File.read(prompt_file).sub(/\n\z/, "")
  end

  def expected_prompt(base: default_prompt, mode: "disabled", issue: nil, skipped: false,
    extra_path: nil, extra: nil, prompt_path: "docs/AGENT_PROMPT.txt",
    agent_name: "test-agent", git_mode: "developer-author",
    developer_name: "Test Developer", developer_email: "developer@example.test")
    app = mode == "app"
    lines = [
      base,
      "",
      "----",
      "Session context:",
      "- Repository root: #{repository}",
      "- Current branch: main",
      "- GitHub repository: #{OWNER}/#{REPOSITORY}",
      "- GitHub access mode: #{mode}",
      "- GitHub App slug: #{app ? APP_SLUG : "disabled"}",
      "- GitHub token expires at: #{app ? TOKEN_EXPIRY : "n/a"}",
      "- Agent: #{agent_name}",
      "- Git mode: #{git_mode}",
      "- Prompt file: #{prompt_path}",
      "- Issue fetch skipped: #{skipped ? 1 : 0}",
      "GitHub tool-use policy for this session:"
    ]

    if app
      lines.concat([
        "- App mode provides repository write capability for this session.",
        "- Autonomous implementation of a supplied issue may activate the repository publication contract in AGENTS.md, including commit, push, pull-request publication, and verification when required.",
        "- Issue context alone does not require publication, and App mode alone does not require publication; determine the working mode from the task, human instructions, and repository state.",
        "- Use shell tools for GitHub operations.",
        "- Prefer git, gh, and curl with the launcher-managed session credentials.",
        "- Git authentication obtains a freshness-aware credential automatically through GIT_ASKPASS.",
        '- For gh and direct GitHub API operations, obtain the authoritative freshness-aware token from "$AGENT_GITHUB_TOKEN_HELPER" before each operation; launch-time GH_TOKEN, GITHUB_TOKEN, and INSTALL_TOKEN values are compatibility values only.',
        "- Before invoking an authenticated gh or direct GitHub API operation, require the helper to complete successfully and return a nonempty credential. If acquisition fails or returns empty output, do not invoke the operation, use compatibility or ambient credentials, or expose credential contents.",
        "- Apply the same successful and nonempty acquisition requirement to the authorised forced-refresh retry.",
        "- Example for an authenticated gh operation (the subshell keeps the credential out of the surrounding shell):",
        "  ```sh",
        "  (",
        '    if token="$("$AGENT_GITHUB_TOKEN_HELPER")" && [ -n "$token" ]; then',
        '      GH_TOKEN="$token" gh repo view',
        "    else",
        "      printf '%s\\n' \"GitHub credential acquisition failed.\" >&2",
        "      exit 1",
        "    fi",
        "  )",
        "  ```",
        "- If an authorised GitHub operation is prevented by credible signs of an execution-context restriction, such as denied process inspection or signalling, restricted network access, DNS failure, or an explicit host indication, treat these as possible context restrictions rather than conclusive proof. Where available and permitted by the effective approval policy, request narrowly scoped execution approval through the normal Codex mechanism for the relevant credential acquisition and GitHub operation.",
        "- Run credential acquisition and its associated GitHub operation together in a suitable approved execution context. Do not reuse a credential acquisition result from a failed restricted-context invocation. Approval does not change the GitHub App credential or its authority, bypass the sandbox, change persistent permissions, or authorise an otherwise prohibited operation.",
        "- If approval is unavailable, denied, or the approved operation still fails, stop and report the failure. Do not repeatedly request broader permissions for an unexplained failure.",
        '- If and only if a helper-derived credential receives a clear authentication failure such as HTTP 401 or an explicit invalid/expired-credential response, obtain one replacement with "$AGENT_GITHUB_TOKEN_HELPER --force-refresh" and retry the exact same operation once.',
        "- Execution-context recovery and credential refresh are separate: approval does not reset or bypass the one-time forced-refresh limit, and context, process-permission, DNS, or other connectivity failures do not justify forced refresh.",
        "- HTTP 403, HTTP 404, permission or policy failures, rate limits, network failures, and generic command failures are not sufficient evidence for forced refresh.",
        "- If the exact retry fails, stop. Do not refresh again, change the operation, seek GitHub App source credentials, or use ambient developer credentials.",
        "- GitHub App source credentials remain launcher-only; the helper can request bounded renewal but cannot mint credentials independently.",
        "- Do not use internal GitHub tools, connectors, or built-in GitHub actions for pull requests, issues, branches, labels, comments, or repository mutations.",
        "- Do not fall back to any non-shell GitHub integration if a shell-based GitHub command fails.",
        "- If a GitHub operation cannot be completed through shell tools with the provided credentials, stop and report the failure clearly."
      ])
    else
      lines.concat([
        "- GitHub access is disabled for this session.",
        "- Do not use git, gh, curl, SSH, credential helpers, internal GitHub tools, connectors, or built-in GitHub actions to access GitHub.",
        "- Do not attempt to use human developer credentials or ambient machine credentials for GitHub access.",
        "- If GitHub access is required to complete a task, stop and report that this session was launched with GitHub disabled."
      ])
    end

    lines << "- Extra prompt file: #{extra_path}" if extra_path
    if developer_name || developer_email
      display_name = developer_name.to_s.empty? ? "unknown" : developer_name
      display_email = developer_email.to_s.empty? ? "" : " <#{developer_email}>"
      lines << "- Launched by: #{display_name}#{display_email}"
    end

    lines.concat(["", "----", "Issue context:"])
    if issue.nil?
      lines << "- No GitHub issue was provided for this session"
    elsif skipped
      lines << "- Issue: ##{issue}"
      lines << if app
        "- GitHub issue fetch was skipped by --skip-issue-fetch"
      else
        "- GitHub issue fetch was skipped because GitHub access is disabled"
      end
    else
      fixture = JSON.parse(File.read(issue_json))
      lines.concat([
        "- Issue: ##{issue}",
        "- Title: #{fixture.fetch("title")}",
        "- URL: #{fixture.fetch("html_url")}"
      ])
      labels = fixture.fetch("labels").map { |label| label.fetch("name") }.join(", ")
      lines << "- Labels: #{labels}" unless labels.empty?
      lines.concat(["", "Issue body:", fixture.fetch("body")])
    end

    lines.concat(["", "----", "Additional instructions:", extra]) if extra_path
    lines.join("\n")
  end

  private

  def marker_pid(path)
    return nil unless File.file?(path)

    Integer(File.read(path), 10)
  rescue ArgumentError, Errno::ENOENT
    nil
  end

  def latest_marker_pid(pattern)
    paths = Dir[File.join(renewal_control_dir, pattern)]
    path = paths.max_by do |candidate|
      File.basename(candidate)[/\d+/].to_i
    end
    marker_pid(path) if path
  end

  def build_repository
    FileUtils.mkdir_p(File.join(repository, "scripts"))
    FileUtils.mkdir_p(File.join(repository, "docs"))
    @launcher = File.join(repository, "scripts", "run_codex.sh")
    @prompt_file = File.join(repository, "docs", "AGENT_PROMPT.txt")
    @extra_prompt_file = File.join(repository, "docs", "EXTRA_PROMPT.txt")
    FileUtils.cp(BASELINE_LAUNCHER, launcher, preserve: true)
    FileUtils.cp(TELEMETRY_HELPER, File.join(repository, "scripts", "agent_run_telemetry.sh"), preserve: true)
    FileUtils.cp(USAGE_HELPER, File.join(repository, "scripts", "agent_run_usage.sh"), preserve: true)
    FileUtils.cp(USAGE_COLLECTOR, File.join(repository, "scripts", "agent_run_usage_collector.rb"), preserve: true)
    File.chmod(0o755, launcher)
    File.write(prompt_file, "Base prompt for launcher tests.\n")

    git("init", "-q", "-b", "main")
    git("config", "user.name", "Fixture Committer")
    git("config", "user.email", "fixture@example.test")
    git("remote", "add", "origin", "https://github.com/#{OWNER}/#{REPOSITORY}.git")
    commit_all("Initial synthetic repository")
  end

  def git(*arguments)
    stdout, stderr, status = Open3.capture3(
      {
        "HOME" => home,
        "XDG_CONFIG_HOME" => File.join(home, ".config"),
        "GIT_CONFIG_NOSYSTEM" => "1",
        "PATH" => "/usr/bin:/bin",
        "TMPDIR" => tmpdir
      },
      "git",
      *arguments,
      chdir: repository,
      unsetenv_others: true
    )
    return stdout if status.success?

    raise "fixture git command failed: git #{arguments.join(" ")}\n#{stderr}"
  end

  def executable(name, content)
    path = File.join(@fake_bin, name)
    File.write(path, content)
    File.chmod(0o755, path)
    path
  end

  def build_fakes
    executable("git", <<~RUBY)
      #!#{RbConfig.ruby} --disable=gems
      if ENV["FAKE_GIT_STATUS_FAILURE"] == "1" && ARGV.include?("--porcelain=v1")
        warn "synthetic Git status failure"
        exit 88
      end
      if ARGV == ["rev-parse", "--abbrev-ref", "HEAD"] && ENV["FAKE_MUTATE_EXTRA_PROMPT_PATH"]
        File.binwrite(ENV.fetch("FAKE_MUTATE_EXTRA_PROMPT_PATH"), ENV.fetch("FAKE_MUTATE_EXTRA_PROMPT_CONTENT"))
      end
      exec "/usr/bin/git", *ARGV
    RUBY

    executable("chmod", <<~RUBY)
      #!#{RbConfig.ruby} --disable=gems
      if ENV["FAKE_FAIL_READY_CHMOD"] == "1" && ARGV.last.include?("/renewal-worker.ready")
        warn "synthetic readiness publication failure"
        exit 1
      end
      exec "/bin/chmod", *ARGV
    RUBY

    executable("mv", <<~RUBY)
      #!#{RbConfig.ruby} --disable=gems
      marker = ENV["FAKE_RENEWAL_CONTROL_DIR"] && File.join(ENV.fetch("FAKE_RENEWAL_CONTROL_DIR"), "fail-metadata-publication")
      if marker && File.exist?(marker) && ARGV.last.end_with?("/current-token.meta")
        File.delete(marker)
        warn "synthetic metadata publication failure"
        exit 1
      end
      destination = ARGV.last
      system "/bin/mv", *ARGV
      exit $?.exitstatus unless $?.success?
      if ENV["FAKE_RENEWAL_CONTROL_DIR"]
        state = if destination.end_with?("/current-token.meta")
          "current-token-meta"
        elsif destination.end_with?("/current-token")
          "current-token"
        elsif destination.end_with?("/renewal-result")
          "renewal-result"
        end
        File.open(ENV.fetch("FAKE_EVENT_LOG"), "a", 0o600) { |file| file.puts("state:\#{state}-published") } if state
      end
    RUBY

    executable("codex", <<~RUBY)
      #!#{RbConfig.ruby}
      require "fileutils"
      require "json"
      require "socket"
      require "uri"

      if ARGV == ["--version"]
        File.binwrite(#{@codex_version_env_log.dump}, JSON.generate(ENV.to_h))
        File.write(#{@codex_version_probe_pid_file.dump}, Process.pid.to_s)
        if File.exist?(#{@codex_version_read_stdin_marker.dump})
          File.binwrite(#{@codex_version_stdin_log.dump}, STDIN.read)
        end
        exit 1 if File.exist?(#{@codex_version_failure_marker.dump})
        sleep 30 if File.exist?(#{@codex_version_hang_marker.dump})
        if File.exist?(#{@codex_version_stream_marker.dump})
          loop do
            begin
              STDOUT.write("codex 1.2.3\n" + ("x" * 4096))
              STDOUT.flush
            rescue Errno::EPIPE
              sleep 0.01
            end
          end
        end
        STDOUT.write(File.binread(#{@codex_version_output.dump}))
        exit 0
      end

      def state(name)
        return "unset" unless ENV.key?(name)
        return "empty" if ENV[name].empty?
        "set"
      end

      token = JSON.parse(File.read(ENV.fetch("FAKE_TOKEN_JSON")))["token"]
      safe_values = %w[
        AGENT_NAME AGENT_GIT_MODE AGENT_LAUNCHED_BY_NAME AGENT_LAUNCHED_BY_EMAIL
        AGENT_REPO_ROOT AGENT_GITHUB_ACCESS_MODE AGENT_PROMPT_FILE AGENT_ISSUE_NUMBER
        AGENT_EXTRA_PROMPT_FILE AGENT_GITHUB_TOKEN_HELPER OUTCOME_TOKEN_HELPER AGENT_OUTCOME_TOKEN_HELPER
        GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME
        GIT_COMMITTER_EMAIL GH_CONFIG_DIR GIT_ASKPASS GIT_TERMINAL_PROMPT
        GCM_INTERACTIVE SSH_AUTH_SOCK GIT_SSH GIT_SSH_COMMAND SSH_ASKPASS
        GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0 GIT_CONFIG_KEY_1
        GIT_CONFIG_VALUE_1 GIT_CONFIG_KEY_2 GIT_CONFIG_VALUE_2 PATH
        SYNTHETIC_UNRELATED_VARIABLE
      ]
      secrets = %w[GH_TOKEN GITHUB_TOKEN GITHUB_PAT INSTALL_TOKEN]
      sources = %w[
        GITHUB_APP_ID GITHUB_APP_INSTALLATION_ID GITHUB_APP_PRIVATE_KEY_PATH
        JWT TOKEN_JSON AGENT_LAUNCHER_TEST_MODE FAKE_RENEWAL_CONTROL_DIR
        FAKE_TOKEN_SEQUENCE_JSON FAKE_TOKEN_ATTEMPT_FILE FAKE_LAUNCHER_CLOCK
      ]
      record = {
        "executable" => File.basename($PROGRAM_NAME),
        "args" => ARGV,
        "cwd" => Dir.pwd,
        "env" => safe_values.to_h { |name| [name, {"state" => state(name), "value" => ENV[name]}] },
        "secret_env" => secrets.to_h { |name| [name, {"state" => state(name), "matches_installation_token" => ENV[name] == token}] },
        "source_env" => sources.to_h { |name| [name, {"state" => state(name)}] }
      }
      record["stdin"] = STDIN.read if ENV["FAKE_CODEX_READ_STDIN"] == "1"
      File.open(ENV.fetch("FAKE_CODEX_LOG"), "a", 0o600) { |file| file.puts(JSON.generate(record)) }
      File.open(ENV.fetch("FAKE_EVENT_LOG"), "a", 0o600) { |file| file.puts("codex:start") }
      if ENV["FAKE_CODEX_OTLP_JSON"]
        exporter = ARGV.find { |argument| argument.include?("otel.exporter=") }
        abort "missing launcher-owned Codex OTel exporter" unless exporter
        endpoint = exporter[/endpoint = "([^"]+)"/, 1]
        usage_token = exporter[/"x-agent-run-usage-token" = "([0-9a-f]+)"/, 1]
        uri = URI(endpoint)
        body = ENV.fetch("FAKE_CODEX_OTLP_JSON")
        socket = TCPSocket.new(uri.host, uri.port)
        socket.write("POST \#{uri.path} HTTP/1.1\r\nHost: \#{uri.host}\r\nContent-Type: application/json\r\nContent-Length: \#{body.bytesize}\r\nx-agent-run-usage-token: \#{usage_token}\r\nConnection: close\r\n\r\n\#{body}")
        response = socket.read
        socket.close
        abort "Codex OTel fixture was rejected" unless response.include?("200 OK")
      end
      case ENV["FAKE_CODEX_GIT_ACTION"]
      when "untracked"
        File.binwrite("child-untracked.txt", "created by fake Codex\n")
      when "commit"
        File.binwrite("child-commit.txt", "created by fake Codex\n")
        system("git", "add", "child-commit.txt") && system("git", "commit", "-q", "-m", "Fake Codex commit") or exit 91
      end
      if ENV["FAKE_CODEX_MUTATE_OUTCOME_HELPER"]
        File.binwrite(ENV.fetch("FAKE_CODEX_MUTATE_OUTCOME_HELPER"), ENV.fetch("FAKE_CODEX_MUTATE_OUTCOME_CONTENT"))
        File.chmod(0o755, ENV.fetch("FAKE_CODEX_MUTATE_OUTCOME_HELPER"))
      end
      if ENV["FAKE_CODEX_MUTATE_TOKEN_HELPER"] == "1"
        File.binwrite(ENV.fetch("AGENT_GITHUB_TOKEN_HELPER"), ENV.fetch("FAKE_CODEX_MUTATE_TOKEN_HELPER_CONTENT"))
        File.chmod(0o700, ENV.fetch("AGENT_GITHUB_TOKEN_HELPER"))
      end
      if ENV["FAKE_CODEX_CREATE_OUTCOME_TOOL_DIR"]
        directory = ENV.fetch("FAKE_CODEX_CREATE_OUTCOME_TOOL_DIR")
        FileUtils.mkdir_p(directory)
        %w[gh ruby].each do |name|
          path = File.join(directory, name)
          File.binwrite(path, "#!/bin/sh\nexit 97\n")
          File.chmod(0o700, path)
        end
      end

      warn ENV.fetch("FAKE_WORKLOAD_STDERR_MARKER") if ENV["FAKE_WORKLOAD_STDERR_MARKER"]

      if ENV["FAKE_CODEX_WAIT"] == "1"
        Signal.trap("INT") do
          File.open(ENV.fetch("FAKE_SIGNAL_LOG"), "a", 0o600) { |file| file.puts("INT") }
          File.open(ENV.fetch("FAKE_EVENT_LOG"), "a", 0o600) { |file| file.puts("codex:signal:INT") }
          exit Integer(ENV.fetch("FAKE_CODEX_SIGNAL_EXIT", "130"), 10)
        end
        Signal.trap("TERM") do
          File.open(ENV.fetch("FAKE_SIGNAL_LOG"), "a", 0o600) { |file| file.puts("TERM") }
          File.open(ENV.fetch("FAKE_EVENT_LOG"), "a", 0o600) { |file| file.puts("codex:signal:TERM") }
          exit Integer(ENV.fetch("FAKE_CODEX_SIGNAL_EXIT", "143"), 10) unless ENV["FAKE_CODEX_IGNORE_TERM"] == "1"
        end
        File.write(ENV.fetch("FAKE_CODEX_STARTED"), Process.pid.to_s)
        sleep 0.01 until File.exist?(ENV.fetch("FAKE_CODEX_RELEASE"))
      else
        File.write(ENV.fetch("FAKE_CODEX_STARTED"), Process.pid.to_s)
      end

      exit Integer(ENV.fetch("FAKE_CODEX_EXIT", "0"), 10)
    RUBY
    FileUtils.cp(File.join(@fake_bin, "codex"), File.join(@fake_bin, "alternate-codex"))

    executable("curl", <<~RUBY)
      #!#{RbConfig.ruby}
      require "json"

      abort "unexpected fake curl invocation" unless ENV["FAKE_CURL_MODE"] == "app"
      abort "launcher PATH changed before a security-sensitive command" unless ENV["PATH"] == ENV.fetch("FAKE_EXPECTED_LAUNCHER_PATH")
      if (argv_log = ENV["FAKE_CURL_ARGV_LOG"])
        File.open(argv_log, "a", 0o600) { |file| file.puts(JSON.generate(ARGV)) }
      end
      method = "GET"
      headers = []
      connect_timeout = nil
      max_time = nil
      url = nil
      index = 0
      while index < ARGV.length
        case ARGV[index]
        when "-X"
          method = ARGV.fetch(index + 1)
          index += 2
        when "-H"
          headers << ARGV.fetch(index + 1)
          index += 2
        when "-d"
          index += 2
        when "--connect-timeout"
          connect_timeout = ARGV.fetch(index + 1)
          index += 2
        when "--max-time"
          max_time = ARGV.fetch(index + 1)
          index += 2
        else
          value = ARGV[index]
          url = value if value.start_with?("https://")
          index += 1
        end
      end
      authorization = headers.find { |header| header.start_with?("Authorization: ") }.to_s
      token = JSON.parse(File.read(ENV.fetch("FAKE_TOKEN_JSON"))).fetch("token")
      owner = ENV.fetch("FAKE_EXPECTED_OWNER")
      repository = ENV.fetch("FAKE_EXPECTED_REPO")
      installation = ENV.fetch("FAKE_EXPECTED_INSTALLATION_ID")
      app_auth = authorization.start_with?("Authorization: Bearer ") && (token.nil? || !authorization.end_with?(token))
      installation_auth = !token.to_s.empty? && authorization == "Authorization: Bearer \#{token}"
      issue_prefix = "https://api.github.com/repos/\#{owner}/\#{repository}/issues/"
      issue_id = url.to_s.delete_prefix(issue_prefix)
      endpoint, expected_method, fixture, auth_matches = if url == "https://api.github.com/app"
        ["app", "GET", ENV.fetch("FAKE_APP_JSON"), app_auth]
      elsif url == "https://api.github.com/app/installations/\#{installation}/access_tokens"
        ["token", "POST", ENV.fetch("FAKE_TOKEN_JSON"), app_auth]
      elsif url == "https://api.github.com/repos/\#{owner}/\#{repository}"
        ["repository", "GET", ENV.fetch("FAKE_REPOSITORY_JSON"), installation_auth]
      elsif url.start_with?(issue_prefix) && !issue_id.empty? && issue_id.each_char.all? { |character| character >= "0" && character <= "9" }
        ["issue", "GET", ENV.fetch("FAKE_ISSUE_JSON"), installation_auth]
      else
        abort "unexpected curl URL"
      end
      abort "unexpected curl method for \#{endpoint}" unless method == expected_method

      response = nil
      sequence_attempt = nil
      if endpoint == "token" && ENV["FAKE_TOKEN_SEQUENCE_JSON"]
        sequence = JSON.parse(File.read(ENV.fetch("FAKE_TOKEN_SEQUENCE_JSON")))
        sequence_attempt = if File.exist?(ENV.fetch("FAKE_TOKEN_ATTEMPT_FILE"))
          Integer(File.read(ENV.fetch("FAKE_TOKEN_ATTEMPT_FILE")), 10)
        else
          0
        end
        attempt_file = ENV.fetch("FAKE_TOKEN_ATTEMPT_FILE")
        attempt_temp = "\#{attempt_file}.tmp.\#{Process.pid}"
        File.write(attempt_temp, (sequence_attempt + 1).to_s)
        File.rename(attempt_temp, attempt_file)
        response = sequence.fetch(sequence_attempt, sequence.last)
      end

      File.open(ENV.fetch("FAKE_EVENT_LOG"), "a", 0o600) do |file|
        attempt = sequence_attempt.nil? ? "" : " attempt=\#{sequence_attempt + 1}"
        failure = response&.fetch("failure", false)
        outcome = if sequence_attempt.nil?
          ""
        elsif failure
          " outcome=\#{failure == true ? 'failure' : failure}"
        else
          " outcome=success"
        end
        timeouts = if connect_timeout || max_time
          " connect_timeout=\#{connect_timeout || 'unset'} max_time=\#{max_time || 'unset'}"
        else
          ""
        end
        file.puts("curl:\#{endpoint}\#{attempt}\#{outcome} method=\#{method} url=\#{url} auth_matches_expected=\#{auth_matches}\#{timeouts}")
      end
      abort "unexpected authorization category for \#{endpoint}" unless auth_matches
      if endpoint == "token" && response&.fetch("wait", false)
        control_dir = ENV.fetch("FAKE_RENEWAL_CONTROL_DIR")
        ordinal = sequence_attempt + 1
        File.write(File.join(control_dir, "token-attempt-\#{ordinal}.started"), Process.pid.to_s)
        release = File.join(control_dir, "token-attempt-\#{ordinal}.release")
        sleep 0.01 until File.exist?(release)
      end
      abort "synthetic GitHub request failure" if response&.fetch("failure", false)
      STDOUT.write(response ? JSON.generate(response) : File.read(fixture))
      if endpoint == "token" && sequence_attempt
        File.open(ENV.fetch("FAKE_EVENT_LOG"), "a", 0o600) do |file|
          file.puts("curl:token-complete attempt=\#{sequence_attempt + 1}")
        end
      end
    RUBY

    executable("jq", <<~RUBY)
      #!#{RbConfig.ruby}
      require "json"

      query = ARGV.reject { |argument| argument == "-r" }.last
      begin
        value = JSON.parse(STDIN.read)
      rescue JSON::ParserError
        warn "invalid synthetic JSON"
        exit 4
      end
      result = case query
      when ".slug // empty" then value["slug"]
      when ".token // empty" then value["token"]
      when ".expires_at // empty" then value["expires_at"]
      when ".id // empty" then value["id"]
      when ".full_name // empty" then value["full_name"]
      when ".default_branch // empty" then value["default_branch"]
      when ".number // empty" then value["number"]
      when ".pull_request != null" then !value["pull_request"].nil?
      when '.title // ""' then value.fetch("title", "")
      when '.html_url // .url // ""' then value["html_url"] || value["url"] || ""
      when '.body // ""' then value.fetch("body", "")
      when '[.labels[].name] | join(", ")' then Array(value["labels"]).map { |label| label["name"] }.join(", ")
      when "del(.token)" then value.reject { |key, _| key == "token" }
      when "." then value
      else
        warn "unsupported synthetic jq query"
        exit 5
      end
      if result.is_a?(Hash) || result.is_a?(Array)
        puts JSON.generate(result)
      elsif result == true || result == false
        puts result
      elsif !result.nil?
        puts result
      end
    RUBY

    executable("openssl", <<~RUBY)
      #!#{RbConfig.ruby}
      require "base64"
      require "digest"

      events = ENV.fetch("FAKE_EVENT_LOG")
      case ARGV.first
      when "pkey"
        File.open(events, "a", 0o600) { |file| file.puts("openssl:key-check") }
        exit(ENV["FAKE_KEY_VALID"] == "1" ? 0 : 1)
      when "base64"
        STDOUT.write(Base64.strict_encode64(STDIN.read))
      when "dgst"
        if ARGV.include?("-sign")
          sources_present = %w[GITHUB_APP_ID GITHUB_APP_INSTALLATION_ID GITHUB_APP_PRIVATE_KEY_PATH].all? do |name|
            ENV.key?(name) && !ENV[name].empty?
          end
          File.open(events, "a", 0o600) { |file| file.puts("openssl:sign source_credentials_present=\#{sources_present}") }
          STDIN.read
          STDOUT.write("synthetic-signature")
        else
          path = ARGV.last
          STDOUT.write("SHA2-256(\#{path})= \#{Digest::SHA256.file(path).hexdigest}\n")
        end
      else
        warn "unexpected synthetic openssl invocation"
        exit 2
      end
    RUBY

    executable("launcher-test-sleep", <<~RUBY)
      #!#{RbConfig.ruby} --disable=gems

      control_dir = ENV.fetch("FAKE_RENEWAL_CONTROL_DIR")
      ordinal_path = File.join(control_dir, "wait-count")
      ordinal = File.exist?(ordinal_path) ? Integer(File.read(ordinal_path), 10) + 1 : 1
      File.write(ordinal_path, ordinal.to_s)
      File.write(File.join(control_dir, "wait-\#{ordinal}.pid"), Process.pid.to_s)
      File.write(File.join(control_dir, "wait-\#{ordinal}.started"), ARGV.fetch(0))
      File.open(ENV.fetch("FAKE_EVENT_LOG"), "a", 0o600) do |file|
        file.puts("renewal:wait seconds=\#{ARGV.fetch(0)} ordinal=\#{ordinal}")
      end
      release = File.join(control_dir, "release-\#{ordinal}")
      sleep 0.01 until File.exist?(release)
    RUBY

    executable("launcher-test-gate", <<~RUBY)
      #!#{RbConfig.ruby} --disable=gems

      control_dir = ENV.fetch("FAKE_RENEWAL_CONTROL_DIR")
      transition = ARGV.fetch(0)
      count_path = File.join(control_dir, "gate-\#{transition}.count")
      ordinal = File.exist?(count_path) ? Integer(File.read(count_path), 10) + 1 : 1
      File.write(count_path, ordinal.to_s)
      enabled = File.join(control_dir, "gate-\#{transition}-\#{ordinal}.enabled")
      exit 0 unless File.exist?(enabled)

      File.write(File.join(control_dir, "gate-\#{transition}-\#{ordinal}.started"), Process.pid.to_s)
      release = File.join(control_dir, "gate-\#{transition}-\#{ordinal}.release")
      sleep 0.01 until File.exist?(release)
    RUBY

    executable("date", <<~RUBY)
      #!#{RbConfig.ruby} --disable=gems
      clock = ENV["FAKE_HELPER_CLOCK"] || ENV["FAKE_LAUNCHER_CLOCK"]
      if clock && ARGV == ["+%s"]
        puts File.read(clock).strip
      else
        exec "/bin/date", *ARGV
      end
    RUBY

    executable("sleep", <<~RUBY)
      #!#{RbConfig.ruby} --disable=gems
      File.write(ENV.fetch("FAKE_HELPER_WAIT_MARKER"), Process.pid.to_s) if ENV["FAKE_HELPER_WAIT_MARKER"]
      if ENV["FAKE_HELPER_CLOCK"]
        path = ENV.fetch("FAKE_HELPER_CLOCK")
        File.write(path, (Integer(File.read(path), 10) + Integer(ARGV.fetch(0), 10)).to_s)
      else
        exec "/bin/sleep", *ARGV
      end
    RUBY
  end

  def build_api_fixtures
    File.write(key_file, PRIVATE_KEY_CONTENT)
    File.chmod(0o600, key_file)
    write_json(app_json, {"slug" => APP_SLUG})
    write_json(token_json, {"token" => INSTALLATION_TOKEN, "expires_at" => TOKEN_EXPIRY})
    configure_token_sequence(
      token_response(INSTALLATION_TOKEN),
      token_response(RENEWED_INSTALLATION_TOKEN)
    )
    write_json(repository_json, {
      "id" => 4242,
      "full_name" => "#{OWNER}/#{REPOSITORY}",
      "default_branch" => "main"
    })
    write_json(issue_json, {
      "number" => 7,
      "title" => "Synthetic issue with 'single' and \"double\" quotes",
      "html_url" => "https://github.com/#{OWNER}/#{REPOSITORY}/issues/7",
      "labels" => [{"name" => "testing"}, {"name" => "safety"}],
      "body" => "## Markdown and Unicode ✓\n\n`backticks` $(touch SHOULD_NOT_EXIST); pipe | redirect > file\nA final line."
    })
  end
end
