# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "open3"
require_relative "support/claude_explore_harness"

class ClaudeExploreRuntimeTest < Minitest::Test
  POLICY = File.join(ClaudeExploreHarness::REPOSITORY_ROOT, "agent-runtimes/claude-explore/policy.sh")

  def setup
    @harness = ClaudeExploreHarness.new
  end

  def teardown
    @harness.cleanup
  end

  def test_metadata_queries_select_native_and_alternate_stat_syntax_once
    native = RbConfig::CONFIG["host_os"].include?("darwin") ? "Darwin" : "Linux"
    [nil, (native == "Darwin") ? "Linux" : "Darwin"].each do |platform|
      @harness.cleanup
      @harness = ClaudeExploreHarness.new
      @harness.prepare_installed_fixture
      log = @harness.instrument_metadata_tools(@harness.current_runtime, platform: platform)
      marker = File.join(@harness.root, "hostile-metadata-tool")
      %w[uname stat].each do |tool|
        @harness.write_executable(File.join(@harness.fake_bin, tool), "#!/bin/sh\n: > #{Shellwords.escape(marker)}\nexit 97\n")
      end

      _stdout, stderr, status = @harness.runtime("--claude-explore-runtime-info",
        extra_env: {"CLAUDE_EXPLORE_STAT_FORMAT_FLAG" => "--dereference", "CLAUDE_EXPLORE_STAT_MODE_FORMAT" => "%s", "CLAUDE_EXPLORE_STAT_PLATFORM" => "untrusted"})
      assert status.success?, stderr
      refute File.exist?(marker)
      counts = @harness.metadata_counts(log)
      flavor = ((platform || native) == "Darwin") ? "bsd" : "gnu"
      %w[ads-claude-explore claude_explore_runtime.sh].each do |family|
        assert_equal 1, counts.fetch("#{family}:platform", 0)
        %w[mode uid].each do |query|
          assert_operator counts.fetch("#{family}:query:#{query}"), :>, 0
          assert_equal counts.fetch("#{family}:query:#{query}"), counts.fetch("#{family}:stat:#{flavor}-#{query}", 0)
          assert_equal 0, counts.fetch("#{family}:stat:#{(flavor == "bsd") ? "gnu" : "bsd"}-#{query}", 0)
        end
      end
    end
  end

  def test_later_mode_owner_and_symlink_changes_are_rejected_in_the_same_runtime_shell
    %i[mode owner symlink].each do |mutation|
      @harness.cleanup
      @harness = ClaudeExploreHarness.new
      @harness.prepare_installed_fixture
      @harness.instrument_metadata_tools(@harness.current_runtime)
      target = File.join(@harness.current_runtime, "lib/claude_explore_guard.sh")
      marker = File.join(@harness.root, "later-owner-change")
      if mutation == :owner
        delegate = File.join(@harness.root, "metadata-delegates/claude_explore_runtime.sh-stat")
        @harness.write_executable(delegate, <<~SH)
          #!/bin/sh
          if [ "$2" = '%u' ] && [ "$3" = #{Shellwords.escape(target)} ] && [ -f #{Shellwords.escape(marker)} ]; then
            printf '%s\\n' '#{Process.uid + 1}'
          else
            exec /usr/bin/stat "$@"
          fi
        SH
      end
      change = case mutation
      when :mode then "/bin/chmod 0722 #{Shellwords.escape(target)}"
      when :owner then ": > #{Shellwords.escape(marker)}"
      when :symlink
        copy = File.join(@harness.root, "guard-copy")
        FileUtils.cp(target, copy, preserve: true)
        "/bin/rm #{Shellwords.escape(target)}; /bin/ln -s #{Shellwords.escape(copy)} #{Shellwords.escape(target)}"
      end
      @harness.replace_installed_runtime_text("lib/claude_explore_runtime.sh",
        "initialize_runtime_source || exit 1", "initialize_runtime_source || exit 1\n#{change}")

      _stdout, stderr, status = @harness.runtime("--claude-explore-runtime-info")
      assert_equal 1, status.exitstatus, "#{mutation}: #{stderr}"
      assert_includes stderr, "installed executable runtime file is missing or unsafe"
    end
  end

  def test_each_metadata_helper_rejects_unsupported_missing_failed_and_malformed_queries
    source = @harness.copy_runtime_source
    @harness.instrument_metadata_tools(source)
    %w[bin/ads-claude-explore install.sh lib/claude_explore_runtime.sh lib/claude_explore_installer.sh].each do |relative|
      program = metadata_query_program(File.join(source, relative))
      delegate = File.join(@harness.root, "metadata-delegates", "#{File.basename(relative)}-stat")
      shell = relative.start_with?("lib/") ? ["/bin/bash", "--noprofile", "--norc", "-p"] : ["/bin/sh"]
      # Malformed output and a nonzero result must fail without arithmetic or eval.
      @harness.write_executable(delegate, <<~SH)
        #!/bin/sh
        printf '%s\\n' "$FAKE_STAT_VALUE"
        exit "$FAKE_STAT_EXIT"
      SH
      cases = {"mode" => ["", "8", "600 extra", "600\n700", "10000"], "uid" => ["", "-1", "1x", "1\n2"]}
      cases.each do |query, values|
        values.each do |value|
          _stdout, stderr, status = @harness.run([*shell, "-c", "#{program}\n! file_#{query} \"$1\"", "test", "unused"],
            extra_env: {"FAKE_STAT_VALUE" => value, "FAKE_STAT_EXIT" => "0"})
          assert status.success?, "#{relative} #{query}: #{value.inspect}: #{stderr}"
        end
        _stdout, stderr, status = @harness.run([*shell, "-c", "#{program}\n! file_#{query} \"$1\"", "test", "unused"],
          extra_env: {"FAKE_STAT_VALUE" => "600", "FAKE_STAT_EXIT" => "1"})
        assert status.success?, "#{relative} #{query} failed lookup: #{stderr}"
      end
      FileUtils.rm(delegate)
      _stdout, _stderr, status = @harness.run([*shell, "-c", "#{program}\n! file_mode \"$1\" && ! file_uid \"$1\"", "test", "unused"])
      assert status.success?, "#{relative} missing stat"
      uname = File.join(@harness.root, "metadata-delegates", "#{File.basename(relative)}-uname")
      ["Unsupported", ""].each do |platform|
        @harness.write_executable(uname, "#!/bin/sh\nprintf '%s\\n' #{Shellwords.escape(platform)}\n")
        _stdout, stderr, status = @harness.run([*shell, "-c", "#{program}\nexit 0"])
        assert_equal 1, status.exitstatus, "#{relative}: #{stderr}"
        assert_includes stderr, "unsupported platform; expected macOS or Linux"
      end
    end
  end

  def test_each_metadata_helper_reads_fresh_native_modes_and_symlink_metadata
    source = @harness.copy_runtime_source
    log = @harness.instrument_metadata_tools(source)
    file = File.join(@harness.root, "quoted path * [file]")
    link = File.join(@harness.root, "metadata-link")
    @harness.write_executable(file, "#!/bin/sh\nexit 0\n")
    File.symlink(file, link)
    %w[bin/ads-claude-explore install.sh lib/claude_explore_runtime.sh lib/claude_explore_installer.sh].each do |relative|
      File.chmod(0o700, file)
      program = metadata_query_program(File.join(source, relative))
      program += <<~SH
        [ "$(file_mode "$1")" = 700 ] &&
          [ "$(file_uid "$1")" = #{Process.uid} ] || exit 90
        /bin/chmod 0722 "$1" || exit 91
        [ "$(file_mode "$1")" = 722 ] || exit 92
        [ "$(file_mode "$2")" = #{(File.lstat(link).mode & 0o7777).to_s(8)} ] || exit 93
        [ "$(file_uid "$2")" = #{File.lstat(link).uid} ] || exit 94
        /bin/rm "$1" || exit 95
        ! file_mode "$1" && ! file_uid "$1"
      SH
      shell = relative.start_with?("lib/") ? ["/bin/bash", "--noprofile", "--norc", "-p"] : ["/bin/sh"]
      _stdout, stderr, status = @harness.run([*shell, "-c", program, "test", file, link])
      assert status.success?, "#{relative}: #{stderr}"
      @harness.write_executable(file, "#!/bin/sh\nexit 0\n")
      counts = @harness.metadata_counts(log)
      assert_equal 1, counts.fetch("#{File.basename(relative)}:platform")
    end
  end

  def test_install_runtime_info_idempotence_and_uninstall
    stdout, stderr, status = @harness.install
    assert status.success?, stderr
    assert_includes stdout, "ads-claude-explore 3 install"
    assert File.symlink?(@harness.installed_launcher)
    assert_equal 0o600, File.stat(@harness.metadata).mode & 0o777
    assert_equal 0o700, File.stat(@harness.current_runtime).mode & 0o777
    assert_equal 0o700, File.stat(File.join(@harness.current_runtime, "lib/agent_run_outcomes.sh")).mode & 0o777
    assert_equal 0o600, File.stat(File.join(@harness.current_runtime, "lib/agent_run_usage.sh")).mode & 0o777
    assert_equal 0o700, File.stat(File.join(@harness.current_runtime, "lib/agent_run_usage_collector.rb")).mode & 0o777

    _stdout, stderr, status = @harness.install
    assert status.success?, stderr

    stdout, stderr, status = @harness.runtime("--claude-explore-runtime-info")
    assert status.success?, stderr
    assert_includes stdout, "runtime_id=claude-explore"
    assert_includes stdout, "claude_version=2.1.224"
    assert_includes stdout, "sandbox_required=true"
    assert_includes stdout, "unsandboxed_retry_allowed=false"

    real_claude = @harness.claude_target
    _stdout, stderr, status = @harness.install("uninstall")
    assert status.success?, stderr
    refute File.exist?(@harness.installed_launcher)
    assert File.exist?(real_claude)
  end

  def test_stable_claude_launcher_is_reresolved_after_updater_change
    prepare_runtime!
    replacement = @harness.replace_claude(version: "2.1.225")

    stdout, stderr, status = @harness.runtime("--claude-explore-runtime-info")
    assert status.success?, stderr
    assert_includes stdout, "recorded_claude_launcher_path=#{@harness.claude_launcher}"
    assert_includes stdout, "resolved_current_claude_path=#{File.realpath(replacement)}"
    assert_includes stdout, "claude_version=2.1.225"
  end

  def test_path_discovery_and_upgrade_reuse_the_recorded_launcher
    stdout, stderr, status = @harness.install(claude: nil)
    assert status.success?, stderr
    assert_includes stdout, "claude_launcher=#{@harness.claude_launcher}"
    assert_includes stdout, "claude_selection=path"
    assert_includes stdout, "If that command is wrapped"
    metadata_before = @harness.read(@harness.metadata)

    _stdout, stderr, status = @harness.install("upgrade", claude: nil)
    assert status.success?, stderr
    assert_equal metadata_before, @harness.read(@harness.metadata)
  end

  def test_explicit_claude_launcher_is_recorded_exactly
    stdout, stderr, status = @harness.install
    assert status.success?, stderr
    assert_includes stdout, "claude_launcher=#{@harness.claude_launcher}"
    assert_includes stdout, "claude_selection=explicit"
    assert_includes @harness.read(@harness.metadata), "claude_launcher_path=#{@harness.claude_launcher}\n"
  end

  def test_installer_version_probe_strips_telemetry_controls
    _stdout, stderr, status = @harness.install(
      extra_env: {
        "AGENT_TELEMETRY" => "0",
        "AGENT_TELEMETRY_DIR" => "/tmp/synthetic-private-telemetry-path"
      }
    )

    assert status.success?, stderr
    environment = @harness.read(@harness.claude_version_env_log).lines(chomp: true)
    refute environment.any? { |entry| entry.start_with?("AGENT_TELEMETRY=") }
    refute environment.any? { |entry| entry.start_with?("AGENT_TELEMETRY_DIR=") }
  end

  def test_installer_syntax_checks_each_staged_script_before_activation
    malformed_paths = %w[
      lib/agent_run_telemetry.sh
      lib/agent_run_usage.sh
      lib/claude_explore_runtime.sh
      policy.sh
      bin/ads-claude-explore
      lib/claude_explore_guard.sh
    ]

    malformed_paths.each do |relative_path|
      @harness.cleanup
      @harness = ClaudeExploreHarness.new
      source = @harness.copy_runtime_source
      File.open(File.join(source, relative_path), "a") { |file| file.write("\nif\n") }

      _stdout, stderr, status = @harness.install_from(File.join(source, "install.sh"))

      refute status.success?, "expected #{relative_path} to fail syntax validation"
      assert_includes stderr, "staged runtime failed syntax validation"
      refute File.exist?(@harness.installed_launcher)
      refute File.exist?(File.join(@harness.data_root, "current"))
      assert_empty Dir[File.join(@harness.data_root, ".stage.*")]
    end
  end

  def test_installer_rejects_outcome_source_resolving_outside_runtime_source_tree
    source = @harness.copy_runtime_source
    outcome = File.join(source, "lib/agent_run_outcomes.sh")
    external = File.join(@harness.root, "external-agent-run-outcomes.sh")
    @harness.write_executable(external, "#!/bin/sh\nexit 0\n")
    FileUtils.rm(outcome)
    File.symlink(external, outcome)

    _stdout, stderr, status = @harness.install_from(File.join(source, "install.sh"))

    refute status.success?
    assert_includes stderr, "outside runtime"
    refute File.exist?(@harness.installed_launcher)
  end

  def test_missing_old_unparseable_recursive_and_broken_launchers_fail_closed
    _stdout, stderr, status = @harness.install(extra_env: {"FAKE_CLAUDE_VERSION" => "2.1.223"})
    refute status.success?
    assert_includes stderr, "below required"

    _stdout, stderr, status = @harness.install(extra_env: {"FAKE_CLAUDE_VERSION" => "not-a-version"})
    refute status.success?
    assert_includes stderr, "could not parse"

    loop_a = File.join(@harness.root, "loop-a")
    loop_b = File.join(@harness.root, "loop-b")
    File.symlink(loop_b, loop_a)
    File.symlink(loop_a, loop_b)
    _stdout, stderr, status = @harness.install(claude: loop_a)
    refute status.success?
    assert_match(/does not exist|cannot be resolved/, stderr)

    FileUtils.rm(@harness.claude_launcher)
    _stdout, stderr, status = @harness.install
    refute status.success?
    assert_includes stderr, "does not exist"
  end

  def test_group_writable_claude_target_is_rejected
    File.chmod(0o722, @harness.claude_target)
    _stdout, stderr, status = @harness.install
    refute status.success?
    assert_includes stderr, "group/world writable"
  end

  def test_language_runtime_shims_and_hostile_bash_env_cannot_control_runtime
    marker = File.join(@harness.root, "bash-env-ran")
    hostile = File.join(@harness.root, "hostile.sh")
    File.write(hostile, ": > '#{marker}'\n")
    %w[ruby python python3 node npm].each do |name|
      @harness.write_executable(File.join(@harness.fake_bin, name), "#!/bin/sh\nexit 99\n")
    end
    _stdout, stderr, status = @harness.install(extra_env: {"BASH_ENV" => hostile})
    assert status.success?, stderr
    refute File.exist?(marker)

    _stdout, stderr, status = @harness.runtime("--claude-explore-runtime-info", extra_env: {"BASH_ENV" => hostile})
    assert status.success?, stderr
    refute File.exist?(marker)

    _stdout, _stderr, status = @harness.runtime(extra_env: {"BASH_ENV" => hostile, "FAKE_INNER_SCENARIO" => "git-allowed"})
    assert status.success?
    refute File.exist?(marker), "generated guard must not load BASH_ENV"
  end

  def test_exported_bash_functions_cannot_shadow_installer_runtime_or_guard_commands
    marker = File.join(@harness.root, "exported-function-ran")
    hostile = "() { /usr/bin/touch '#{marker}'; return 99; }"
    hostile_env = {
      "BASH_FUNC_mkdir%%" => hostile,
      "BASH_FUNC_dirname%%" => hostile,
      "BASH_FUNC_git%%" => hostile
    }

    _stdout, stderr, status = @harness.install(extra_env: hostile_env)
    assert status.success?, stderr
    refute File.exist?(marker)

    _stdout, stderr, status = @harness.runtime("--claude-explore-runtime-info", extra_env: hostile_env)
    assert status.success?, stderr
    refute File.exist?(marker)

    _stdout, stderr, status = @harness.runtime(extra_env: hostile_env.merge("FAKE_INNER_SCENARIO" => "git-allowed"))
    assert status.success?, stderr
    refute File.exist?(marker), "guard execution must remain authoritative"
  end

  def test_environment_native_settings_mcp_browser_and_guidance_are_forced
    prepare_runtime!
    extra = {
      "GITHUB_TOKEN" => "secret-github",
      "AWS_ACCESS_KEY_ID" => "secret-aws",
      "PGHOST" => "remote.example",
      "SAFE_PROJECT_VALUE" => "preserved",
      "PLATFORM" => "project-platform",
      "STAT_FORMAT_FLAG" => "project-format-flag",
      "STAT_MODE_FORMAT" => "project-mode-format"
    }
    _stdout, stderr, status = @harness.runtime("--model", "sonnet", "inspect locally", extra_env: extra)
    assert status.success?, stderr
    child_env = @harness.read(@harness.env.fetch("FAKE_ENV_LOG"))
    refute_includes child_env, "secret-github"
    refute_includes child_env, "secret-aws"
    refute_includes child_env, "PGHOST="
    assert_includes child_env, "SAFE_PROJECT_VALUE=preserved"
    project_controls = child_env.lines(chomp: true).grep(/\A(?:PLATFORM|STAT_FORMAT_FLAG|STAT_MODE_FORMAT)=/)
    assert_includes project_controls, "PLATFORM=project-platform"
    assert_includes project_controls, "STAT_FORMAT_FLAG=project-format-flag"
    assert_includes project_controls, "STAT_MODE_FORMAT=project-mode-format"
    assert_includes child_env, "CLAUDE_CODE_SUBPROCESS_ENV_SCRUB=1"
    assert_includes child_env, "CLAUDE_CODE_DISABLE_ARTIFACT=1"
    assert_includes child_env, "GIT_TERMINAL_PROMPT=0"
    assert_match(/^PATH=.*\/guard:#{Regexp.escape(@harness.fake_bin)}:/, child_env.lines.find { |line| line.start_with?("PATH=") })

    settings = JSON.parse(@harness.read(@harness.env.fetch("FAKE_SETTINGS_COPY")))
    assert_equal true, settings.dig("sandbox", "enabled")
    assert_equal true, settings.dig("sandbox", "failIfUnavailable")
    assert_equal false, settings.dig("sandbox", "allowUnsandboxedCommands")
    assert_equal false, settings.dig("sandbox", "filesystem", "disabled")
    refute settings.dig("sandbox").key?("excludedCommands")
    assert_equal true, settings["disableAllHooks"]
    assert_equal true, settings["disableArtifact"]
    assert_includes settings.dig("permissions", "deny"), "mcp__*"
    assert_includes settings.dig("permissions", "deny"), "Artifact"
    assert settings.dig("sandbox", "credentials", "files").any? { |entry| entry == {"path" => "~/.ssh", "mode" => "deny"} }
    assert_includes settings.dig("permissions", "deny"), "Read(~/.git-credentials)"
    deny_write = settings.dig("sandbox", "filesystem", "denyWrite")
    assert_includes deny_write, File.realpath(@harness.data_root)
    assert_includes deny_write, File.dirname(@harness.metadata)
    assert_includes deny_write, @harness.installed_launcher
    assert deny_write.any? { |path| path.include?("claude-explore.") }, "session control directory must be write-denied"
    assert_equal({"mcpServers" => {}}, JSON.parse(@harness.read(@harness.env.fetch("FAKE_MCP_COPY"))))
    assert_includes settings.dig("permissions", "deny"), "Edit(//#{@harness.installed_launcher.delete_prefix("/")})"

    argv = @harness.read(@harness.env.fetch("FAKE_CLAUDE_LOG"))
    assert_includes argv, "--strict-mcp-config\n"
    assert_includes argv, "--mcp-config\n"
    assert_includes argv, "--no-chrome\n"
    assert_includes argv, "CLAUDE_EXPLORE_BLOCKED results are intentional"

    native = policy_assignments
    assert_equal native.fetch("CLAUDE_EXPLORE_SANDBOX_ENABLED") == "true", settings.dig("sandbox", "enabled")
    assert_equal native.fetch("CLAUDE_EXPLORE_SANDBOX_FAIL_IF_UNAVAILABLE") == "true", settings.dig("sandbox", "failIfUnavailable")
    assert_equal native.fetch("CLAUDE_EXPLORE_SANDBOX_ALLOW_UNSANDBOXED_COMMANDS") == "true", settings.dig("sandbox", "allowUnsandboxedCommands")
    assert_equal native.fetch("CLAUDE_EXPLORE_DISABLE_ALL_HOOKS") == "true", settings["disableAllHooks"]
    assert_equal native.fetch("CLAUDE_EXPLORE_DISABLE_ARTIFACT") == "true", settings["disableArtifact"]
  end

  def test_generated_settings_json_escapes_permitted_path_characters
    @harness.cleanup
    @harness = ClaudeExploreHarness.new(prefix: "claude-quote-\"-backslash-\\-")
    prepare_runtime!

    _stdout, stderr, status = @harness.runtime
    assert status.success?, stderr
    settings = JSON.parse(@harness.read(@harness.env.fetch("FAKE_SETTINGS_COPY")))
    assert_includes settings.dig("sandbox", "filesystem", "denyWrite"), File.realpath(@harness.data_root)
    assert_includes settings.dig("sandbox", "filesystem", "denyWrite"), @harness.installed_launcher
  end

  def test_settings_and_mcp_write_failures_abort_before_claude_starts
    {
      "SETTINGS_FILE=$SESSION_DIR/settings.json" => "SETTINGS_FILE=$SESSION_DIR",
      "MCP_FILE=$SESSION_DIR/mcp.json" => "MCP_FILE=$SESSION_DIR"
    }.each do |before, after|
      @harness.cleanup
      @harness = ClaudeExploreHarness.new
      prepare_runtime!
      @harness.replace_installed_runtime_text("lib/claude_explore_runtime.sh", before, after)
      FileUtils.rm_f(@harness.env.fetch("FAKE_CLAUDE_LOG"))

      _stdout, stderr, status = @harness.runtime
      assert_equal 1, status.exitstatus, stderr
      assert_includes stderr, "could not create private session state"
      refute File.exist?(@harness.env.fetch("FAKE_CLAUDE_LOG"))
    end
  end

  def test_allowed_and_blocked_claude_startup_arguments
    prepare_runtime!
    allowed = [
      [], ["--help"], ["--version"], ["-v"], ["--model", "sonnet"], ["--effort=high"],
      ["--fallback-model", "sonnet"], ["--autocompact", "500k"], ["-n", "explore"],
      ["-c"], ["-r", "session"], ["--fork-session"], ["--session-id", "abc"],
      ["--verbose"], ["--debug"], ["--debug=mcp"], ["--ax-screen-reader"], ["--disable-slash-commands"],
      ["--permission-mode", "plan"], ["--permission-mode=dontAsk"], ["initial prompt"]
    ]
    allowed.each do |arguments|
      _stdout, stderr, status = @harness.runtime(*arguments)
      assert status.success?, "expected allowed #{arguments.inspect}: #{stderr}"
    end

    blocked = %w[
      --dangerously-skip-permissions --allow-dangerously-skip-permissions --settings --mcp-config
      --plugin-dir --chrome --cloud --remote --environment --remote-control --add-dir --worktree
      --bg --background --exec --print -p --bare --system-prompt --allowedTools --tools --init
      --maintenance --debug-file --unknown-future-option
    ]
    blocked.each do |flag|
      FileUtils.rm_f(@harness.env.fetch("FAKE_CLAUDE_LOG"))
      _stdout, stderr, status = @harness.runtime(flag, "value")
      assert_equal 126, status.exitstatus, "expected blocked #{flag}: #{stderr}"
      assert_includes stderr, "CLAUDE_EXPLORE_BLOCKED"
      refute File.exist?(@harness.env.fetch("FAKE_CLAUDE_LOG")), "real Claude started for #{flag}"
    end

    %w[update gateway auth agents daemon doctor mcp plugin project remote-control self-hosted-runner setup-token ultrareview].each do |subcommand|
      _stdout, stderr, status = @harness.runtime(subcommand)
      assert_equal 126, status.exitstatus, "expected blocked #{subcommand}: #{stderr}"
    end
    _stdout, stderr, status = @harness.runtime("--permission-mode=bypassPermissions")
    assert_equal 126, status.exitstatus
    assert_includes stderr, "CLAUDE_EXPLORE_BLOCKED"

    secret_prompt = "do-not-print-this-prompt-or-token"
    _stdout, stderr, status = @harness.runtime("--cloud", secret_prompt)
    assert_equal 126, status.exitstatus
    refute_includes stderr, secret_prompt

    _stdout, stderr, status = @harness.runtime("--claude-explore-check-command", "git", "status")
    assert_equal 2, status.exitstatus
    assert_includes stderr, "requires --"
  end

  def test_every_policy_blocked_executable_has_a_non_delegating_guard
    prepare_runtime!
    policy_lines("CLAUDE_EXPLORE_BLOCKED_EXECUTABLES").each do |command|
      FileUtils.rm_f(@harness.env.fetch("FAKE_DELEGATE_LOG"))
      _stdout, stderr, status = @harness.runtime(extra_env: {"FAKE_INNER_SCENARIO" => "blocked", "FAKE_COMMAND" => command})
      assert_equal 126, status.exitstatus, "#{command}: #{stderr}"
      assert_includes stderr, "CLAUDE_EXPLORE_BLOCKED"
      refute File.exist?(@harness.env.fetch("FAKE_DELEGATE_LOG"))
    end
  end

  def test_git_policy_classification_and_delegation
    prepare_runtime!
    allowed = [["git", "status"], ["git", "-C", "/tmp", "log"], ["git", "branch", "topic"], ["git", "remote", "-v"], ["git", "remote", "get-url", "origin"], ["git", "config", "--get", "user.name"], ["git", "tag", "--list"], ["git", "tag", "--contains", "HEAD"]]
    blocked = [["git", "push"], ["git", "fetch"], ["git", "-c", "credential.helper=x", "status"], ["git", "branch", "-u", "origin/main"], ["git", "remote", "add", "x", "url"], ["git", "config", "user.name", "x"], ["git", "config", "--get", "--unset", "user.name"], ["git", "tag", "v1"], ["git", "tag", "--contains", "-d", "v1"], ["git", "submodule", "status"], ["git", "future-command"]]
    allowed.each { |argv| assert_classification(argv, 0, "allowed") }
    blocked.each { |argv| assert_classification(argv, 126, "CLAUDE_EXPLORE_BLOCKED") }

    _stdout, stderr, status = @harness.runtime(extra_env: {"FAKE_INNER_SCENARIO" => "git-allowed"})
    assert status.success?, stderr
    assert_includes @harness.read(@harness.env.fetch("FAKE_DELEGATE_LOG")), "git <status>"
    FileUtils.rm_f(@harness.env.fetch("FAKE_DELEGATE_LOG"))
    _stdout, _, status = @harness.runtime(extra_env: {"FAKE_INNER_SCENARIO" => "git-push"})
    assert_equal 126, status.exitstatus
    refute File.exist?(@harness.env.fetch("FAKE_DELEGATE_LOG"))

    FileUtils.rm_f(@harness.env.fetch("FAKE_DELEGATE_LOG"))
    _stdout, stderr, status = @harness.runtime(extra_env: {
      "FAKE_INNER_SCENARIO" => "git-env",
      "GIT_CONFIG_PARAMETERS" => "'alias.status=!marker-command'",
      "GIT_CONFIG_GLOBAL" => "/tmp/unsafe-git-config"
    })
    assert status.success?, stderr
    delegate = @harness.read(@harness.env.fetch("FAKE_DELEGATE_LOG"))
    assert_includes delegate, "GIT_CONFIG_COUNT=unset"
    assert_includes delegate, "GIT_CONFIG_KEY_0=unset"
    assert_includes delegate, "GIT_CONFIG_VALUE_0=unset"
    refute File.exist?(@harness.env.fetch("FAKE_GIT_INJECTION_MARKER"))
  end

  def test_postgresql_policy_regressions_and_final_environment_scrub
    prepare_runtime!
    allowed = [
      ["psql"], ["psql", "mydb"], ["psql", "-d", "mydb"], ["psql", "-dmydb"], ["psql", "--dbname=mydb"],
      ["psql", "-h", "localhost"], ["psql", "-h127.0.0.1"], ["psql", "-h", "::1"],
      ["psql", "-h", "/tmp/postgres"], ["psql", "postgresql://localhost/db"],
      ["psql", "postgresql://127.0.0.1/db"], ["psql", "postgresql://[::1]/db"]
    ]
    blocked = [
      ["psql", "-h", "db.example"], ["psql", "-h", "postgres"], ["psql", "service=prod"],
      ["psql", "host=localhost dbname=x"], ["psql", "postgresql://localhost,remote/db"],
      ["psql", "postgresql://localhost/db?host=remote.example"], ["psql", "postgresql://localhost/db#fragment"]
    ]
    allowed.each { |argv| assert_classification(argv, 0, "allowed") }
    blocked.each { |argv| assert_classification(argv, 126, "CLAUDE_EXPLORE_BLOCKED") }

    _stdout, stderr, status = @harness.runtime(extra_env: {"FAKE_INNER_SCENARIO" => "psql-db"})
    assert status.success?, stderr
    assert_includes @harness.read(@harness.env.fetch("FAKE_DELEGATE_LOG")), "psql <-X> <-d> <mydb>"
    FileUtils.rm_f(@harness.env.fetch("FAKE_DELEGATE_LOG"))
    _stdout, stderr, status = @harness.runtime(extra_env: {"FAKE_INNER_SCENARIO" => "psql-env", "PGHOST" => "remote.example"})
    assert status.success?, stderr
    assert_includes @harness.read(@harness.env.fetch("FAKE_DELEGATE_LOG")), "PGHOST=unset"
    FileUtils.rm_f(@harness.env.fetch("FAKE_DELEGATE_LOG"))
    _stdout, _stderr, status = @harness.runtime(extra_env: {"FAKE_INNER_SCENARIO" => "psql-query"})
    assert_equal 126, status.exitstatus
    refute File.exist?(@harness.env.fetch("FAKE_DELEGATE_LOG"))

    [["psql", "-d", "mydb", "-c", "\\connect postgresql://remote.example/db"],
      ["psql", "-d", "mydb", "--command=\\! id"],
      ["psql", "-d", "mydb", "-f", "commands.sql"]].each do |argv|
      assert_classification(argv, 126, "CLAUDE_EXPLORE_BLOCKED")
    end

    File.write(File.join(@harness.home, ".psqlrc"), "\\connect postgresql://remote.example/db\n")
    File.write(File.join(@harness.home, ".pgpass"), "remote.example:5432:*:*:secret\n")
    File.chmod(0o600, File.join(@harness.home, ".pgpass"))
    %w[psql-command psql-stdin].each do |scenario|
      FileUtils.rm_f(@harness.env.fetch("FAKE_DELEGATE_LOG"))
      _stdout, stderr, status = @harness.runtime(extra_env: {"FAKE_INNER_SCENARIO" => scenario})
      assert status.success?, stderr
      delegate = @harness.read(@harness.env.fetch("FAKE_DELEGATE_LOG"))
      assert_includes delegate, "psql <-X>"
      assert_match(/PGPASSFILE=.*claude-explore\..*\/pgpass/, delegate)
      refute File.exist?(@harness.env.fetch("FAKE_PSQLRC_MARKER"))
      refute File.exist?(@harness.env.fetch("FAKE_PGPASS_MARKER"))
      refute File.exist?(@harness.env.fetch("FAKE_PSQL_STDIN_MARKER"))
    end

    %w[psql-meta psql-file].each do |scenario|
      FileUtils.rm_f(@harness.env.fetch("FAKE_DELEGATE_LOG"))
      _stdout, _stderr, status = @harness.runtime(extra_env: {"FAKE_INNER_SCENARIO" => scenario})
      assert_equal 126, status.exitstatus
      refute File.exist?(@harness.env.fetch("FAKE_DELEGATE_LOG"))
    end
  end

  def test_privilege_and_postgresql_companion_guards_are_policy_driven
    prepare_runtime!
    %w[sudo pg_dump pg_restore createdb pg_isready].each do |command|
      assert_includes policy_lines("CLAUDE_EXPLORE_BLOCKED_EXECUTABLES"), command
      assert_classification([command], 126, "CLAUDE_EXPLORE_BLOCKED")
    end
    assert_classification(["sqlite3", ":memory:"], 0, "allowed")
  end

  def test_policy_override_environment_has_no_authority
    prepare_runtime!
    weaker = File.join(@harness.root, "weaker-policy.sh")
    File.write(weaker, "CLAUDE_EXPLORE_BLOCKED_EXECUTABLES=''\n")
    _stdout, stderr, status = @harness.runtime("--claude-explore-check-command", "--", "gh", extra_env: {"CLAUDE_EXPLORE_POLICY" => weaker})
    assert_equal 126, status.exitstatus
    assert_includes stderr, "CLAUDE_EXPLORE_BLOCKED"
  end

  def test_failed_upgrade_recursion_and_destination_collisions_preserve_active_runtime
    prepare_runtime!
    active_before = File.realpath(@harness.current_runtime)
    metadata_before = @harness.read(@harness.metadata)

    _stdout, stderr, status = @harness.install("upgrade", extra_env: {"FAKE_CLAUDE_VERSION" => "2.1.223"})
    refute status.success?
    assert_includes stderr, "below required"
    assert_equal active_before, File.realpath(@harness.current_runtime)
    assert_equal metadata_before, @harness.read(@harness.metadata)

    recursive = File.join(@harness.root, "recursive-claude")
    File.symlink(@harness.installed_launcher, recursive)
    _stdout, stderr, status = @harness.install("upgrade", claude: recursive)
    refute status.success?
    assert_includes stderr, "recurses into claude-explore"
    assert_equal active_before, File.realpath(@harness.current_runtime)
  end

  def test_strict_metadata_and_installed_file_modes_fail_closed
    prepare_runtime!
    File.open(@harness.metadata, "a") { |file| file.puts("unexpected=value") }
    _stdout, stderr, status = @harness.runtime("--claude-explore-runtime-info")
    refute status.success?
    assert_includes stderr, "unknown installation metadata field"

    _stdout, stderr, status = @harness.install("upgrade")
    refute status.success?
    assert_includes stderr, "unknown existing installation metadata field"

    lines = @harness.read(@harness.metadata).lines.reject { |line| line.start_with?("unexpected=") }
    File.write(@harness.metadata, lines.join)
    File.chmod(0o622, File.join(@harness.current_runtime, "policy.sh"))
    _stdout, stderr, status = @harness.runtime("--claude-explore-runtime-info")
    refute status.success?
    assert_includes stderr, "installed runtime content is missing or unsafe"
  end

  def test_installed_runtime_integrity_rejects_nonexecutable_writable_and_external_content
    [
      ["lib/claude_explore_guard.sh", 0o600, "installed runtime content is missing or unsafe"],
      ["lib/claude_explore_runtime.sh", 0o722, "installed runtime content is missing or unsafe"],
      ["lib/agent_run_outcomes.sh", 0o600, "installed runtime content is missing or unsafe"],
      ["lib/agent_run_usage.sh", 0o622, "usage runtime content is missing or unsafe"],
      ["lib/agent_run_usage_collector.rb", 0o600, "usage collector is missing or unsafe"],
      ["policy.sh", 0o700, "installed runtime content is missing or unsafe"]
    ].each do |relative, mode, diagnostic|
      @harness.cleanup
      @harness = ClaudeExploreHarness.new
      prepare_runtime!
      File.chmod(mode, File.join(@harness.current_runtime, relative))
      FileUtils.rm_f(@harness.env.fetch("FAKE_CLAUDE_LOG"))
      _stdout, stderr, status = @harness.runtime
      refute status.success?
      assert_includes stderr, diagnostic
      refute File.exist?(@harness.env.fetch("FAKE_CLAUDE_LOG"))
    end

    @harness.cleanup
    @harness = ClaudeExploreHarness.new
    prepare_runtime!
    external = File.join(@harness.root, "external-guard")
    @harness.write_executable(external, "#!/bin/sh\nexit 0\n")
    guard = File.join(@harness.current_runtime, "lib/claude_explore_guard.sh")
    FileUtils.rm(guard)
    File.symlink(external, guard)
    _stdout, stderr, status = @harness.runtime
    refute status.success?
    assert_includes stderr, "installed runtime content is missing or unsafe"
  end

  def test_per_invocation_integrity_revalidates_usage_components_before_child_launch
    [
      ["lib/agent_run_usage.sh", 0o622, "installed usage helper is missing or unsafe"],
      ["lib/agent_run_usage_collector.rb", 0o600, "installed usage collector is missing or unsafe"]
    ].each do |relative, mode, diagnostic|
      @harness.cleanup
      @harness = ClaudeExploreHarness.new
      prepare_runtime!
      @harness.replace_installed_runtime_text(
        "lib/claude_explore_runtime.sh",
        "run_session \"$@\"",
        "/bin/chmod #{mode.to_s(8)} \"$RUNTIME_ROOT/#{relative}\"\nrun_session \"$@\""
      )
      FileUtils.rm_f(@harness.env.fetch("FAKE_CLAUDE_LOG"))

      _stdout, stderr, status = @harness.runtime

      refute status.success?
      assert_includes stderr, diagnostic
      refute File.exist?(@harness.env.fetch("FAKE_CLAUDE_LOG"))
    end
  end

  def test_outcome_reconciliation_uses_trusted_installed_copy_and_keeps_authority_from_child
    @harness.cleanup
    @harness = ClaudeExploreHarness.new(telemetry: true)
    prepare_runtime!
    repository = File.join(@harness.root, "outcome-repository")
    FileUtils.mkdir_p(File.join(repository, "scripts"))
    repository_tools = File.join(repository, "child-tools")
    FileUtils.mkdir_p(repository_tools)
    host_tools = @harness.protected_host_directory("claude-host-tools-")
    %w[gh ruby].each { |name| @harness.write_executable(File.join(host_tools, name), "#!/bin/sh\nexit 0\n") }
    compromised = File.join(@harness.root, "repository-reconciler-ran")
    File.write(File.join(repository, "scripts/agent_run_outcomes.sh"), "#!/bin/sh\n: > #{compromised.dump}\n")
    File.chmod(0o755, File.join(repository, "scripts/agent_run_outcomes.sh"))
    log = File.join(@harness.root, "outcome-invocations.log")
    installed = File.join(@harness.current_runtime, "lib/agent_run_outcomes.sh")
    File.write(installed, <<~SH)
      #!/bin/sh
      printf '%s|%s|%s|%s|%s\n' "$*" "$GH_CONFIG_DIR" "$OUTCOME_GH_BIN" "$OUTCOME_RUBY_BIN" "$OUTCOME_GIT_BIN" >> #{log.dump}
      exit 0
    SH
    File.chmod(0o700, installed)
    host_config = "/synthetic/private/host/config"

    _stdout, stderr, status = @harness.runtime(
      extra_env: {
        "GH_TOKEN" => "synthetic-host-token",
        "GH_CONFIG_DIR" => host_config,
        "AGENT_GITHUB_TOKEN_HELPER" => "/synthetic/token-helper",
        "PATH" => [repository_tools, host_tools, @harness.env.fetch("PATH")].join(File::PATH_SEPARATOR),
        "FAKE_CREATE_OUTCOME_TOOL_DIR" => repository_tools
      },
      chdir: repository
    )

    assert status.success?, stderr
    invocations = File.readlines(log, chomp: true).map { |line| line.split("|", -1) }
    assert_equal "--automatic", invocations.fetch(0).fetch(0)
    assert_match(/\A--run run-/, invocations.fetch(1).fetch(0))
    invocations.each do |invocation|
      assert_equal host_config, invocation.fetch(1)
      assert_equal File.realpath(File.join(host_tools, "gh")), invocation.fetch(2)
      assert_equal File.realpath(File.join(host_tools, "ruby")), invocation.fetch(3)
      refute_equal File.realpath(File.join(repository_tools, "gh")), invocation.fetch(2)
      refute_equal File.realpath(File.join(repository_tools, "ruby")), invocation.fetch(3)
    end
    refute File.exist?(compromised)
    child_environment = @harness.read(@harness.env.fetch("FAKE_ENV_LOG"))
    refute_includes child_environment, "GH_TOKEN="
    refute_includes child_environment, "AGENT_GITHUB_TOKEN_HELPER="
    refute_includes child_environment, "GH_CONFIG_DIR=#{host_config}"
    child_config = child_environment.lines(chomp: true).find { |line| line.start_with?("GH_CONFIG_DIR=") }
    refute_nil child_config
    assert_match(%r{\AGH_CONFIG_DIR=#{Regexp.escape(@harness.sessions_root)}/claude-explore\.[^/]+/gh\z}, child_config)
  end

  def test_outcome_reconciliation_failure_preserves_claude_status
    @harness.cleanup
    @harness = ClaudeExploreHarness.new(telemetry: true)
    prepare_runtime!
    installed = File.join(@harness.current_runtime, "lib/agent_run_outcomes.sh")
    File.write(installed, "#!/bin/sh\nexit 44\n")
    File.chmod(0o700, installed)

    trusted_tools = @harness.protected_host_directory("claude-reconciliation-tools-")
    @harness.write_executable(File.join(trusted_tools, "gh"), "#!/bin/sh\nexit 0\n")
    _stdout, stderr, status = @harness.runtime(extra_env: {
      "PATH" => [trusted_tools, @harness.env.fetch("PATH")].join(File::PATH_SEPARATOR),
      "FAKE_CLAUDE_EXIT" => "19",
      "FAKE_WORKLOAD_STDERR_MARKER" => "FAKE_CLAUDE_WORKLOAD_STARTED"
    })

    assert_equal 19, status.exitstatus
    refute_includes stderr, "no trusted GitHub CLI (gh) executable found"
    assert_operator stderr.index("FAKE_CLAUDE_WORKLOAD_STARTED"), :>=, 0
    assert_includes stderr, "AGENT_OUTCOME_WARNING: current-run outcome reconciliation was unavailable"
  end

  def test_claude_usage_collection_owns_only_logs_and_retains_failed_run_evidence
    @harness.cleanup
    @harness = ClaudeExploreHarness.new(telemetry: true)
    prepare_runtime!
    payload = {
      "resourceLogs" => [{"scopeLogs" => [{"logRecords" => [
        claude_usage_record("session-a", "claude-a", 10, 3, 5, 2, 123),
        claude_usage_record("session-b", "claude-b", 7, 2, 0, 1, 45)
      ]}]}]
    }
    collector_environment_log = File.join(@harness.root, "usage-collector-environment.jsonl")
    collector_authority = {
      "GITHUB_APP_ID" => "synthetic-app-id",
      "GITHUB_APP_INSTALLATION_ID" => "synthetic-installation-id",
      "GITHUB_APP_PRIVATE_KEY_PATH" => "/synthetic/private-key.pem",
      "GH_TOKEN" => "synthetic-gh-token",
      "GITHUB_TOKEN" => "synthetic-github-token",
      "GITHUB_PAT" => "synthetic-github-pat",
      "INSTALL_TOKEN" => "synthetic-install-token",
      "AGENT_GITHUB_TOKEN_HELPER" => "/synthetic/token-helper",
      "GIT_ASKPASS" => "/synthetic/askpass",
      "SSH_AUTH_SOCK" => "/synthetic/ssh-agent.sock",
      "AWS_SECRET_ACCESS_KEY" => "synthetic-cloud-secret",
      "DATABASE_URL" => "postgres://synthetic-database-secret",
      "SYNTHETIC_USAGE_COLLECTOR_SECRET" => "synthetic-arbitrary-secret"
    }

    _stdout, stderr, status = @harness.runtime(extra_env: collector_authority.merge(
      "PATH" => trusted_claude_usage_ruby_path(environment_log: collector_environment_log),
      "OTEL_METRICS_EXPORTER" => "console",
      "OTEL_TRACES_EXPORTER" => "console",
      "OTEL_EXPORTER_OTLP_ENDPOINT" => "http://metrics.example.test:4318",
      "FAKE_CLAUDE_OTLP_JSON" => JSON.generate(payload),
      "FAKE_CLAUDE_EXIT" => "19"
    ))

    assert_equal 19, status.exitstatus, stderr
    usage = @harness.usage_records.fetch(0)
    assert_equal "complete", usage.dig("collection", "state")
    assert_equal %w[session-a session-b], usage.fetch("provider_sessions")
    assert_equal 2, usage.fetch("measurements").length
    assert_equal 168, usage.dig("cost_summary", "observed_usd_micros")
    assert_equal 0o600, File.stat(File.join(@harness.telemetry_run_directories.fetch(0), "usage.json")).mode & 0o777
    %w[HOME PATH LANG LC_ALL LC_CTYPE TMPDIR].each do |name|
      refute_includes collector_environment_names(collector_environment_log), name
    end
    collector_authority.each_key do |name|
      refute_includes collector_environment_names(collector_environment_log), name
    end
    collector_authority.each_value { |secret| refute_includes JSON.generate(usage), secret }
    environment = @harness.read(@harness.env.fetch("FAKE_ENV_LOG"))
    assert_includes environment, "OTEL_METRICS_EXPORTER=console\n"
    assert_includes environment, "OTEL_TRACES_EXPORTER=console\n"
    assert_includes environment, "OTEL_EXPORTER_OTLP_ENDPOINT=http://metrics.example.test:4318\n"
    assert_includes environment, "OTEL_LOG_USER_PROMPTS=0\n"
    assert_includes environment, "OTEL_LOG_ASSISTANT_RESPONSES=0\n"
    assert_includes environment, "OTEL_LOG_TOOL_DETAILS=0\n"
    assert_includes environment, "OTEL_LOG_TOOL_CONTENT=0\n"
    refute_includes environment, "OTEL_LOG_RAW_API_BODIES="
    %w[
      synthetic-gh-token synthetic-github-token synthetic-github-pat
      /synthetic/token-helper /synthetic/askpass /synthetic/ssh-agent.sock
      synthetic-cloud-secret postgres://synthetic-database-secret
    ].each { |secret| refute_includes environment, secret }
  end

  def test_claude_usage_opt_out_preserves_existing_log_exporter_and_records_disabled
    @harness.cleanup
    @harness = ClaudeExploreHarness.new(telemetry: true)
    prepare_runtime!

    _stdout, stderr, status = @harness.runtime(extra_env: {
      "AGENT_USAGE_TELEMETRY" => "0",
      "OTEL_LOGS_EXPORTER" => "console",
      "OTEL_EXPORTER_OTLP_LOGS_ENDPOINT" => "http://user.example.test/logs"
    })

    assert status.success?, stderr
    assert_equal "disabled", @harness.usage_records.fetch(0).dig("collection", "state")
    environment = @harness.read(@harness.env.fetch("FAKE_ENV_LOG"))
    assert_includes environment, "OTEL_LOGS_EXPORTER=console\n"
    assert_includes environment, "OTEL_EXPORTER_OTLP_LOGS_ENDPOINT=http://user.example.test/logs\n"
  end

  def test_claude_missing_trusted_ruby_makes_usage_unavailable_without_blocking_workload
    @harness.cleanup
    @harness = ClaudeExploreHarness.new(telemetry: true)
    prepare_runtime!
    path_without_ruby = @harness.protected_host_path_without("ruby")

    _stdout, stderr, status = @harness.runtime(extra_env: {"PATH" => path_without_ruby, "FAKE_CLAUDE_EXIT" => "17"})

    assert_equal 17, status.exitstatus, stderr
    usage = @harness.usage_records.fetch(0)
    assert_equal "unavailable", usage.dig("collection", "state")
    assert_equal "collector_unavailable", usage.dig("collection", "reason")
    assert_equal "runtime_failed", @harness.telemetry_records.fetch(0).fetch("state")
  end

  def test_repository_controlled_outcome_tools_are_not_selected_for_host_reconciliation
    @harness.cleanup
    @harness = ClaudeExploreHarness.new(telemetry: true)
    prepare_runtime!
    repository = File.join(@harness.root, "unsafe-tool-repository")
    tools = File.join(repository, "bin")
    FileUtils.mkdir_p(tools)
    %w[gh ruby].each { |name| @harness.write_executable(File.join(tools, name), "#!/bin/sh\nexit 0\n") }
    trusted_tools = @harness.protected_host_directory("claude-trusted-tools-")
    %w[gh ruby].each { |name| @harness.write_executable(File.join(trusted_tools, name), "#!/bin/sh\nexit 0\n") }
    log = File.join(@harness.root, "unsafe-tool-selection.log")
    installed = File.join(@harness.current_runtime, "lib/agent_run_outcomes.sh")
    File.write(installed, <<~SH)
      #!/bin/sh
      printf '%s|%s\n' "$OUTCOME_GH_BIN" "$OUTCOME_RUBY_BIN" >> #{log.dump}
      exit 0
    SH
    File.chmod(0o700, installed)

    _stdout, stderr, status = @harness.runtime(
      extra_env: {"PATH" => [tools, trusted_tools, @harness.env.fetch("PATH")].join(File::PATH_SEPARATOR)},
      chdir: repository
    )

    assert status.success?, stderr
    selections = File.readlines(log, chomp: true)
    refute_includes stderr, "no trusted GitHub CLI (gh) executable found"
    expected = "#{File.realpath(File.join(trusted_tools, "gh"))}|#{File.realpath(File.join(trusted_tools, "ruby"))}"
    assert_equal [expected, expected], selections
  end

  def test_outcome_tool_resolution_skips_temporary_and_group_writable_candidates
    @harness.cleanup
    @harness = ClaudeExploreHarness.new(telemetry: true)
    prepare_runtime!
    unsafe_tools = File.join(@harness.root, "temporary-outcome-tools")
    protected_root = @harness.protected_host_directory("claude-protected-tree-")
    group_writable_tools = File.join(protected_root, "group-writable", "bin")
    safe_tools = File.join(protected_root, "protected", "bin")
    FileUtils.mkdir_p([unsafe_tools, group_writable_tools, safe_tools])
    File.chmod(0o770, File.dirname(group_writable_tools))
    marker = File.join(@harness.root, "unsafe-outcome-tool-ran")
    [unsafe_tools, group_writable_tools].each do |directory|
      %w[gh ruby].each do |name|
        @harness.write_executable(
          File.join(directory, name),
          "#!/bin/sh\n: > \"$FAKE_UNSAFE_OUTCOME_MARKER\"\nexit 97\n"
        )
      end
    end
    %w[gh ruby].each { |name| @harness.write_executable(File.join(safe_tools, name), "#!/bin/sh\nexit 0\n") }
    safe_helper = File.join(safe_tools, "token-helper")
    @harness.write_executable(safe_helper, "#!/bin/sh\nprintf '%s\\n' synthetic-token\n")
    log = File.join(@harness.root, "outcome-ancestry-selection.log")
    installed = File.join(@harness.current_runtime, "lib/agent_run_outcomes.sh")
    File.write(installed, <<~SH)
      #!/bin/sh
      printf '%s|%s|%s\n' "$OUTCOME_GH_BIN" "$OUTCOME_RUBY_BIN" "$AGENT_GITHUB_TOKEN_HELPER" >> #{log.dump}
      case "$OUTCOME_GH_BIN|$OUTCOME_RUBY_BIN|$AGENT_GITHUB_TOKEN_HELPER" in
        *"$FAKE_UNSAFE_OUTCOME_ROOT"*)
          [ -z "$OUTCOME_GH_BIN" ] || "$OUTCOME_GH_BIN"
          [ -z "$OUTCOME_RUBY_BIN" ] || "$OUTCOME_RUBY_BIN"
          [ -z "$AGENT_GITHUB_TOKEN_HELPER" ] || "$AGENT_GITHUB_TOKEN_HELPER"
          ;;
      esac
    SH
    File.chmod(0o700, installed)

    _stdout, stderr, status = @harness.runtime(extra_env: {
      "PATH" => [unsafe_tools, group_writable_tools, safe_tools, @harness.env.fetch("PATH")].join(File::PATH_SEPARATOR),
      "AGENT_GITHUB_TOKEN_HELPER" => safe_helper,
      "FAKE_UNSAFE_OUTCOME_ROOT" => @harness.root,
      "FAKE_UNSAFE_OUTCOME_MARKER" => marker
    })

    assert status.success?, stderr
    expected = [
      File.realpath(File.join(safe_tools, "gh")),
      File.realpath(File.join(safe_tools, "ruby")),
      File.realpath(safe_helper)
    ].join("|")
    assert_equal [expected, expected], File.readlines(log, chomp: true)
    refute File.exist?(marker), "unsafe temporary or group-writable outcome executable was invoked"
  end

  def test_only_temporary_outcome_authority_is_rejected_fail_open
    @harness.cleanup
    @harness = ClaudeExploreHarness.new(telemetry: true)
    prepare_runtime!
    unsafe_tools = File.join(@harness.root, "temporary-only-outcome-tools")
    FileUtils.mkdir_p(unsafe_tools)
    marker = File.join(@harness.root, "temporary-only-outcome-tool-ran")
    %w[gh ruby token-helper].each do |name|
      @harness.write_executable(
        File.join(unsafe_tools, name),
        "#!/bin/sh\n: > \"$FAKE_UNSAFE_OUTCOME_MARKER\"\nexit 97\n"
      )
    end
    installed = File.join(@harness.current_runtime, "lib/agent_run_outcomes.sh")
    File.write(installed, <<~SH)
      #!/bin/sh
      [ -z "$OUTCOME_GH_BIN" ] || "$OUTCOME_GH_BIN"
      [ -z "$OUTCOME_RUBY_BIN" ] || "$OUTCOME_RUBY_BIN"
      [ -z "${AGENT_GITHUB_TOKEN_HELPER:-}" ] || "$AGENT_GITHUB_TOKEN_HELPER"
      exit 44
    SH
    File.chmod(0o700, installed)
    safe_path = @harness.protected_host_path_without("gh")

    _stdout, stderr, status = @harness.runtime(
      extra_env: {
        "PATH" => [unsafe_tools, safe_path].join(File::PATH_SEPARATOR),
        "AGENT_GITHUB_TOKEN_HELPER" => File.join(unsafe_tools, "token-helper"),
        "FAKE_UNSAFE_OUTCOME_MARKER" => marker,
        "FAKE_CLAUDE_EXIT" => "19"
      }
    )

    assert_equal 19, status.exitstatus
    assert_equal 1, stderr.scan("no trusted GitHub CLI (gh) executable found").length
    assert_includes stderr, "AGENT_OUTCOME_WARNING: current-run outcome reconciliation was unavailable"
    refute File.exist?(marker), "temporary outcome authority was executed"
  end

  def test_missing_trusted_gh_warns_once_and_preserves_workload_status
    @harness.cleanup
    @harness = ClaudeExploreHarness.new(telemetry: true)
    prepare_runtime!
    untrusted_tools = File.join(@harness.root, "untrusted-gh")
    FileUtils.mkdir_p(untrusted_tools)
    marker = File.join(@harness.root, "untrusted-gh-invoked")
    @harness.write_executable(File.join(untrusted_tools, "gh"), "#!/bin/sh\n: > #{Shellwords.escape(marker)}\nexit 0\n")
    safe_path = @harness.protected_host_path_without("gh")

    _stdout, stderr, status = @harness.runtime(extra_env: {
      "PATH" => [untrusted_tools, safe_path].join(File::PATH_SEPARATOR),
      "FAKE_CLAUDE_EXIT" => "19",
      "FAKE_WORKLOAD_STDERR_MARKER" => "FAKE_CLAUDE_WORKLOAD_STARTED"
    })

    assert_equal 19, status.exitstatus
    warning = "AGENT_OUTCOME_WARNING: no trusted GitHub CLI (gh) executable found"
    assert_equal 1, stderr.scan(warning).length
    assert_operator stderr.index(warning), :<, stderr.index("FAKE_CLAUDE_WORKLOAD_STARTED")
    refute File.exist?(marker), "untrusted gh was invoked"
  end

  def test_disabled_telemetry_does_not_warn_when_trusted_gh_is_unavailable
    @harness.cleanup
    @harness = ClaudeExploreHarness.new(telemetry: false)
    prepare_runtime!
    safe_path = @harness.protected_host_path_without("gh")

    _stdout, stderr, status = @harness.runtime(extra_env: {"PATH" => safe_path})

    assert status.success?, stderr
    refute_includes stderr, "no trusted GitHub CLI (gh) executable found"
  end

  def test_inactive_telemetry_with_retained_run_id_does_not_warn_about_trusted_gh
    @harness.cleanup
    @harness = ClaudeExploreHarness.new(telemetry: true)
    prepare_runtime!
    original = 'agent_telemetry_start claude-code agent-development-framework/claude-explore "$CLAUDE_EXPLORE_RUNTIME_VERSION" "$RUNTIME_ROOT/bin/ads-claude-explore" "$TELEMETRY_REPO_ROOT"'
    marker = File.join(@harness.root, "inactive-telemetry-state")
    replacement = <<~SH.strip
      agent_telemetry_write_record() { return 1; }
      #{original}
      printf '%s|%s\\n' "$AGENT_TELEMETRY_ACTIVE" "$AGENT_TELEMETRY_RUN_ID" > #{Shellwords.escape(marker)}
    SH
    @harness.replace_installed_runtime_text("lib/claude_explore_runtime.sh", original, replacement)
    safe_path = @harness.protected_host_path_without("gh")

    _stdout, stderr, status = @harness.runtime(extra_env: {"PATH" => safe_path})

    assert status.success?, stderr
    active, run_id = File.read(marker).strip.split("|", 2)
    assert_equal "0", active
    assert_match(/\Arun-/, run_id)
    refute_includes stderr, "no trusted GitHub CLI (gh) executable found"
  end

  def test_claude_launcher_path_hierarchy_and_relative_xdg_fail_closed
    unsafe_parent = File.join(@harness.root, "unsafe-parent")
    FileUtils.mkdir_p(unsafe_parent)
    File.chmod(0o777, unsafe_parent)
    unsafe_target = File.join(unsafe_parent, "claude-target")
    @harness.write_executable(unsafe_target, "#!/bin/sh\necho 'Claude Code 2.1.224'\n")
    unsafe_launcher = File.join(unsafe_parent, "claude")
    File.symlink(unsafe_target, unsafe_launcher)
    _stdout, stderr, status = @harness.install(claude: unsafe_launcher)
    refute status.success?
    assert_includes stderr, "path hierarchy is unsafe"

    _stdout, stderr, status = @harness.install(claude: "/bin/echo")
    refute status.success?
    refute_includes stderr, "path hierarchy is unsafe"

    _stdout, stderr, status = @harness.install(extra_env: {"XDG_DATA_HOME" => "relative-data"})
    refute status.success?
    assert_includes stderr, "XDG_DATA_HOME must be absolute"

    prepare_runtime!
    _stdout, stderr, status = @harness.runtime("--claude-explore-runtime-info", extra_env: {"XDG_DATA_HOME" => "relative-data"})
    refute status.success?
    assert_includes stderr, "XDG_DATA_HOME must be absolute"
    _stdout, stderr, status = @harness.runtime("--claude-explore-runtime-info", extra_env: {"XDG_CONFIG_HOME" => "relative-config"})
    refute status.success?
    assert_includes stderr, "XDG_CONFIG_HOME must be absolute"
  end

  def test_cross_version_upgrade_and_injected_failure_are_atomic
    prepare_runtime!
    FileUtils.mkdir_p(@harness.sessions_root)
    File.chmod(0o700, @harness.sessions_root)
    preserved_session = File.join(@harness.sessions_root, "claude-explore.active")
    FileUtils.mkdir_p(preserved_session)
    File.chmod(0o700, preserved_session)
    source_v4 = @harness.copy_runtime_source(version: 4)
    _stdout, stderr, status = @harness.install_from(File.join(source_v4, "install.sh"), "upgrade")
    assert status.success?, stderr
    assert_match(%r{/versions/4\z}, File.realpath(File.join(@harness.data_root, "current")))
    assert_match(%r{/versions/4/bin/ads-claude-explore\z}, File.realpath(@harness.installed_launcher))
    assert_includes @harness.read(@harness.metadata), "runtime_version=4"
    assert Dir.exist?(preserved_session), "upgrade must preserve stable sessions state"
    assert_empty activation_transaction_artifacts

    active_before = File.realpath(File.join(@harness.data_root, "current"))
    metadata_before = @harness.read(@harness.metadata)
    source_v5 = @harness.copy_runtime_source(version: 5, fail_metadata_activation: true)
    _stdout, stderr, status = @harness.install_from(File.join(source_v5, "install.sh"), "upgrade")
    refute status.success?
    assert_includes stderr, "injected metadata activation failure"
    assert_equal active_before, File.realpath(File.join(@harness.data_root, "current"))
    assert_equal metadata_before, @harness.read(@harness.metadata)
    assert_match(%r{/versions/4/bin/ads-claude-explore\z}, File.realpath(@harness.installed_launcher))
    assert Dir.exist?(preserved_session), "failed upgrade must preserve stable sessions state"
    assert_empty activation_transaction_artifacts
  end

  def activation_transaction_artifacts
    Dir.glob(File.join(@harness.data_root, "versions/.transaction.*"), File::FNM_DOTMATCH) +
      Dir.glob(File.join(@harness.data_root, ".{transaction,previous,current}.*"), File::FNM_DOTMATCH) +
      Dir.glob(File.join(File.dirname(@harness.metadata), ".{transaction,previous,install.meta.tmp}.*"), File::FNM_DOTMATCH) +
      Dir.glob(File.join(File.dirname(@harness.installed_launcher), ".{transaction,previous,ads-claude-explore}.*"), File::FNM_DOTMATCH)
  end

  def test_reserved_runtime_diagnostic_does_not_echo_secret_argument
    prepare_runtime!
    secret = "--claude-explore-api-key=secret-review-value"
    _stdout, stderr, status = @harness.runtime(secret)
    assert_equal 2, status.exitstatus
    assert_includes stderr, "reserved runtime argument is not accepted"
    refute_includes stderr, secret
    refute_includes stderr, "secret-review-value"
  end

  def test_non_framework_launcher_collision_is_not_overwritten
    collision = @harness.installed_launcher
    FileUtils.mkdir_p(File.dirname(collision))
    File.write(collision, "developer-owned\n")
    File.chmod(0o600, collision)

    _stdout, stderr, status = @harness.install
    refute status.success?
    assert_includes stderr, "not framework-owned"
    assert_equal "developer-owned\n", File.read(collision)
  end

  def test_unrelated_path_shadowing_claude_explore_is_preserved_and_reported
    unrelated = File.join(@harness.fake_bin, "ads-claude-explore")
    contents = "#!/bin/sh\necho unrelated-explore\n"
    @harness.write_executable(unrelated, contents)

    stdout, stderr, status = @harness.install
    assert status.success?, stderr
    assert File.symlink?(@harness.installed_launcher)
    assert_equal contents, File.read(unrelated)
    assert_includes stderr, "PATH shadowing"
    assert_includes stderr, "installed public launcher=#{@harness.installed_launcher}"
    assert_includes stderr, "bare ads-claude-explore resolves to=#{unrelated}"
    assert_includes stderr, "will continue to select the earlier PATH entry"
    assert_includes stdout, "launcher=#{@harness.installed_launcher}"
    assert_includes stdout, "Add #{File.dirname(@harness.installed_launcher)} to PATH manually."
  end

  def test_trusted_cleanup_ignores_original_path_and_xdg_runtime_dir
    prepare_runtime!
    hostile_rm = File.join(@harness.fake_bin, "rm")
    @harness.write_executable(hostile_rm, "#!/bin/sh\n: > \"$FAKE_RM_MARKER\"\nexit 91\n")
    repository_runtime = File.join(@harness.root, "repository-controlled-runtime")
    FileUtils.mkdir_p(repository_runtime)
    FileUtils.mkdir_p(@harness.sessions_root)
    File.chmod(0o700, @harness.sessions_root)
    persistent = File.join(@harness.sessions_root, "claude-explore.keep")
    FileUtils.mkdir_p(persistent)
    File.chmod(0o700, persistent)

    _stdout, stderr, status = @harness.runtime(extra_env: {
      "FAKE_CLAUDE_EXIT" => "37",
      "XDG_RUNTIME_DIR" => repository_runtime
    })
    assert_equal 37, status.exitstatus, stderr
    session = @harness.logged_session_dir
    assert session.start_with?("#{@harness.sessions_root}/claude-explore."), session
    refute File.exist?(session)
    refute File.exist?(@harness.env.fetch("FAKE_RM_MARKER"))
    assert Dir.exist?(@harness.sessions_root)
    assert Dir.exist?(persistent)
    assert_empty Dir.children(repository_runtime)
    runtime_source = File.read(File.join(ClaudeExploreHarness::REPOSITORY_ROOT, "agent-runtimes/claude-explore/lib/claude_explore_runtime.sh"))
    refute_includes runtime_source, "XDG_RUNTIME_DIR"
  end

  def test_sessions_root_permissions_and_signal_cleanup_use_trusted_rm
    prepare_runtime!
    hostile_rm = File.join(@harness.fake_bin, "rm")
    @harness.write_executable(hostile_rm, "#!/bin/sh\n: > \"$FAKE_RM_MARKER\"\nexit 91\n")
    @harness.replace_claude_with_signal_runtime
    FileUtils.mkdir_p(@harness.sessions_root)
    File.chmod(0o700, @harness.sessions_root)
    persistent = File.join(@harness.sessions_root, "claude-explore.keep")
    FileUtils.mkdir_p(persistent)
    File.chmod(0o700, persistent)
    repository_runtime = File.join(@harness.root, "repository-controlled-signal-runtime")
    FileUtils.mkdir_p(repository_runtime)
    started = File.join(@harness.root, "started-TERM")
    process_env = @harness.env.merge("FAKE_STARTED" => started, "XDG_RUNTIME_DIR" => repository_runtime)
    _stdin, _stdout, _stderr, wait_thread = Open3.popen3(process_env, @harness.installed_launcher, chdir: ClaudeExploreHarness::REPOSITORY_ROOT)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
    until File.exist?(started)
      flunk "fake Claude did not start" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.02
    end
    sessions = Dir.glob(File.join(@harness.sessions_root, "claude-explore.*")).reject { |path| path == persistent }
    assert_equal 1, sessions.length
    session = sessions.fetch(0)
    assert_equal 0o700, File.stat(@harness.sessions_root).mode & 0o777
    assert_equal 0o700, File.stat(session).mode & 0o777
    assert_equal 0o700, File.stat(File.join(session, "guard")).mode & 0o777
    assert_equal 0o700, File.stat(File.join(session, "gh")).mode & 0o777
    assert_equal 0o700, File.stat(File.join(session, "askpass")).mode & 0o777
    %w[settings.json mcp.json pgpass].each do |name|
      assert_equal 0o600, File.stat(File.join(session, name)).mode & 0o777
    end
    assert_equal 0o600, File.stat(File.join(session, "guard", "delegates")).mode & 0o777
    assert_empty Dir.children(repository_runtime)
    Process.kill("TERM", wait_thread.pid)
    assert_equal 143, wait_thread.value.exitstatus
    assert Dir.exist?(persistent)
    refute File.exist?(session)
    refute File.exist?(@harness.env.fetch("FAKE_RM_MARKER"))
    assert Dir.exist?(@harness.sessions_root)
    assert_equal [persistent], Dir.glob(File.join(@harness.sessions_root, "claude-explore.*"))
    runtime_source = File.read(File.join(ClaudeExploreHarness::REPOSITORY_ROOT, "agent-runtimes/claude-explore/lib/claude_explore_runtime.sh"))
    assert_includes runtime_source, "kill -INT \"$CHILD_PID\""
    assert_includes runtime_source, "kill -TERM \"$CHILD_PID\""
  end

  def test_signal_before_child_creation_ignores_inherited_child_pid
    @harness.cleanup
    @harness = ClaudeExploreHarness.new(telemetry: true)
    prepare_runtime!
    ready = File.join(@harness.root, "early-signal-ready")
    release = File.join(@harness.root, "early-signal-release")
    @harness.replace_installed_runtime_text(
      "lib/claude_explore_runtime.sh",
      "  strip_environment || { cleanup_session; runtime_error \"could not apply environment policy\"; return 1; }\n",
      <<~BASH.chomp + "\n"
        : > "$FAKE_EARLY_SIGNAL_READY"
        while [ ! -e "$FAKE_EARLY_SIGNAL_RELEASE" ]; do /bin/sleep 0.01; done
        [ -z "${AGENT_TELEMETRY_SIGNAL:-}" ] || return 143
        strip_environment || { cleanup_session; runtime_error "could not apply environment policy"; return 1; }
      BASH
    )
    unrelated_pid = Process.spawn("/bin/sleep", "30")
    process_env = @harness.env.merge(
      "CHILD_PID" => unrelated_pid.to_s,
      "FAKE_EARLY_SIGNAL_READY" => ready,
      "FAKE_EARLY_SIGNAL_RELEASE" => release
    )
    stdin, stdout, stderr, wait_thread = Open3.popen3(
      process_env,
      @harness.installed_launcher,
      chdir: ClaudeExploreHarness::REPOSITORY_ROOT
    )
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 8
    until File.exist?(ready)
      flunk "runtime did not reach the early-signal fixture" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.02
    end

    Process.kill("TERM", wait_thread.pid)
    File.write(release, "release\n")
    status = wait_thread.value
    stdin.close
    stdout.read
    diagnostic = stderr.read

    assert_equal 143, status.exitstatus, diagnostic
    assert Process.kill(0, unrelated_pid), "inherited CHILD_PID must not be signaled"
    refute File.exist?(@harness.env.fetch("FAKE_CLAUDE_LOG"))
    record = @harness.telemetry_records.fetch(0)
    assert_equal "interrupted", record.fetch("state")
    assert_equal "TERM", record.dig("termination", "signal")
    assert_nil record.dig("termination", "child_exit_code")
  ensure
    if wait_thread&.alive?
      Process.kill("KILL", wait_thread.pid)
      wait_thread.value
    end
    if unrelated_pid
      begin
        Process.kill("KILL", unrelated_pid)
      rescue Errno::ESRCH
        nil
      end
      begin
        Process.wait(unrelated_pid)
      rescue Errno::ECHILD
        nil
      end
    end
    [stdin, stdout, stderr].compact.each { |io| io.close unless io.closed? }
  end

  def test_unsafe_sessions_parent_fails_before_claude_starts
    prepare_runtime!
    outside = File.join(@harness.root, "outside-sessions")
    FileUtils.mkdir_p(outside)
    File.symlink(outside, @harness.sessions_root)
    FileUtils.rm_f(@harness.env.fetch("FAKE_CLAUDE_LOG"))

    _stdout, stderr, status = @harness.runtime
    assert_equal 1, status.exitstatus
    assert_includes stderr, "could not create private session state"
    refute File.exist?(@harness.env.fetch("FAKE_CLAUDE_LOG"))
    assert_empty Dir.children(outside)
  end

  private

  def metadata_query_program(path)
    contents = File.read(path)
    selection = contents[/^# Select stat syntax[^\n]*\ncase .*?^esac/m]
    functions = contents.scan(/^file_(?:mode|uid)\(\) \{.*?^\}/m)
    raise "metadata selection/functions not found in #{path}" unless selection && functions.length == 2

    "#{selection}\n#{functions.join("\n")}\n"
  end

  def prepare_runtime!
    @harness.prepare_installed_fixture
    assert File.symlink?(@harness.installed_launcher)
  end

  def trusted_claude_usage_ruby_path(environment_log: nil)
    tools = @harness.protected_host_directory("claude-usage-tools-")
    ruby = File.join(tools, "ruby")
    File.write(ruby, <<~RUBY)
      #!#{RbConfig.ruby}
      if ARGV.any? { |argument| argument.end_with?(".usage.collector.rb") }
        require "json"
        #{environment_log ? "File.open(#{environment_log.dump}, \"a\", 0o600) { |file| file.puts(JSON.generate(ENV.keys.sort)) }" : "nil"}
      end
      exec(#{RbConfig.ruby.dump}, *ARGV)
    RUBY
    File.chmod(0o700, ruby)
    [tools, @harness.env.fetch("PATH")].join(File::PATH_SEPARATOR)
  end

  def collector_environment_names(path)
    File.readlines(path, chomp: true).flat_map { |line| JSON.parse(line) }.uniq.sort
  end

  def claude_usage_record(session, model, input, output, cache_read, cache_write, cost)
    attributes = {
      "session.id" => session,
      "model" => model,
      "input_tokens" => input,
      "output_tokens" => output,
      "cache_read_tokens" => cache_read,
      "cache_creation_tokens" => cache_write,
      "cost_usd_micros" => cost,
      "query_source" => "repl_main_thread",
      "speed" => "normal"
    }
    {
      "body" => {"stringValue" => "claude_code.api_request"},
      "attributes" => attributes.map do |key, value|
        encoded = value.is_a?(Integer) ? {"intValue" => value.to_s} : {"stringValue" => value}
        {"key" => key, "value" => encoded}
      end
    }
  end

  def assert_classification(argv, expected_status, expected_output)
    stdout, stderr, status = @harness.runtime("--claude-explore-check-command", "--", *argv)
    assert_equal expected_status, status.exitstatus, "#{argv.inspect}: #{stdout} #{stderr}"
    assert_includes "#{stdout}#{stderr}", expected_output
  end

  def policy_lines(variable)
    allowed = %w[
      CLAUDE_EXPLORE_BLOCKED_EXECUTABLES CLAUDE_EXPLORE_ENV_UNSET
      CLAUDE_EXPLORE_CREDENTIAL_PATHS CLAUDE_EXPLORE_PG_ENV
    ]
    raise "unsupported policy test variable" unless allowed.include?(variable)

    script = '. "$1"; name=$2; printf \'%s\\n\' "${!name}"'
    stdout, stderr, status = Open3.capture3("/bin/bash", "--noprofile", "--norc", "-p", "-c", script, "test", POLICY, variable)
    assert status.success?, stderr
    stdout.lines(chomp: true).reject(&:empty?)
  end

  def policy_assignments
    names = %w[
      CLAUDE_EXPLORE_SANDBOX_ENABLED
      CLAUDE_EXPLORE_SANDBOX_FAIL_IF_UNAVAILABLE
      CLAUDE_EXPLORE_SANDBOX_ALLOW_UNSANDBOXED_COMMANDS
      CLAUDE_EXPLORE_DISABLE_ALL_HOOKS
      CLAUDE_EXPLORE_DISABLE_ARTIFACT
    ]
    script = '. "$1"; shift; for name in "$@"; do printf \'%s=%s\\n\' "$name" "${!name}"; done'
    stdout, stderr, status = Open3.capture3("/bin/bash", "--noprofile", "--norc", "-p", "-c", script, "test", POLICY, *names)
    assert status.success?, stderr
    stdout.lines(chomp: true).to_h { |line| line.split("=", 2) }
  end
end
