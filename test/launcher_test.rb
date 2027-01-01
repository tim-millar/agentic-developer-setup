# frozen_string_literal: true

require "minitest/autorun"
require "timeout"
require_relative "../lib/agent_run_usage/validator"
require_relative "support/launcher_harness"

class LauncherTest < Minitest::Test
  def setup
    @harness = LauncherHarness.new
  end

  def teardown
    @harness&.close
  end

  def test_help_flags_succeed_and_describe_the_supported_interface
    ["--help", "-h"].each do |flag|
      result = @harness.run(flag)

      assert_success(result, flag)
      %w[
        --issue --resume --prompt-file --extra-prompt-file --profile --allow-dirty
        --skip-issue-fetch --help
      ].each { |option| assert_includes result.stdout, option }
    end
    assert_empty @harness.codex_invocations
  end

  def test_missing_option_values_and_non_numeric_issue_are_usage_errors
    [
      ["--issue"], ["--resume"], ["--prompt-file"], ["--extra-prompt-file"], ["--profile"],
      ["--profile", "--issue", "7"], ["--issue", "not-a-number"]
    ].each do |arguments|
      result = @harness.run(*arguments)

      assert_equal 2, result.status.exitstatus, failure_message(arguments.join(" "), result)
      assert_includes result.stderr, "Error:"
    end
    assert_empty @harness.codex_invocations
  end

  def test_unsupported_access_and_git_modes_fail_clearly
    access = @harness.run(env: {"GITHUB_ACCESS_MODE" => "ambient"})
    assert_equal 2, access.status.exitstatus, failure_message("access mode", access)
    assert_includes access.stderr, "unsupported GITHUB_ACCESS_MODE"

    git_mode = @harness.run(env: {"AGENT_GIT_MODE" => "unknown"})
    assert_equal 2, git_mode.status.exitstatus, failure_message("git mode", git_mode)
    assert_includes git_mode.stderr, "unsupported AGENT_GIT_MODE"
    assert_empty @harness.codex_invocations
  end

  def test_unknown_and_double_dash_arguments_preserve_exact_boundaries
    arguments = ["--model", "model with spaces", "--", "$(touch NEVER_CREATED)", "semi;colon", "pipe|data", ""]
    result = @harness.run(*arguments)

    assert_success(result, "argument forwarding")
    assert_equal @harness.expected_codex_args("--model", "model with spaces", "$(touch NEVER_CREATED)", "semi;colon", "pipe|data", "", @harness.expected_prompt),
      @harness.invocation.fetch("args")
    refute File.exist?(File.join(@harness.repository, "NEVER_CREATED"))
    assert_equal @harness.repository, @harness.invocation.fetch("cwd")
    assert_equal 1, @harness.codex_invocations.length
  end

  def test_codex_bin_and_profile_placement_are_exact
    result = @harness.run(
      "--profile", "cli-profile", "--sandbox", "workspace-write",
      env: {"CODEX_BIN" => File.join(@harness.root, "fake-bin", "alternate-codex")}
    )
    assert_success(result, "CLI profile")
    assert_equal "alternate-codex", @harness.invocation.fetch("executable")
    assert_equal ["--profile", "cli-profile", *@harness.expected_codex_args("--sandbox", "workspace-write", @harness.expected_prompt)],
      @harness.invocation.fetch("args")

    @harness.close
    @harness = LauncherHarness.new
    result = @harness.run("--quiet", env: {"CODEX_PROFILE" => "environment-profile"})
    assert_success(result, "environment profile")
    assert_equal ["--profile", "environment-profile", *@harness.expected_codex_args("--quiet", @harness.expected_prompt)],
      @harness.invocation.fetch("args")
  end

  def test_zero_forwarded_arguments_work_with_explicit_bash_for_normal_resume_and_profiles
    result = @harness.run_with_bash("/bin/bash")
    assert_success(result, "explicit Bash normal launch without forwarded arguments")
    assert_equal @harness.expected_codex_args(@harness.expected_prompt), @harness.invocation.fetch("args")
    assert_equal 1, @harness.codex_invocations.length

    @harness = replace_harness
    result = @harness.run_with_bash("/bin/bash", "--resume", "session-36")
    assert_success(result, "explicit Bash resume without forwarded arguments")
    assert_equal @harness.expected_codex_args("resume", "session-36"), @harness.invocation.fetch("args")
    assert_equal 1, @harness.codex_invocations.length

    @harness = replace_harness
    result = @harness.run_with_bash("/bin/bash", env: {"CODEX_PROFILE" => "profile-36"})
    assert_success(result, "explicit Bash profiled normal launch without forwarded arguments")
    assert_equal ["--profile", "profile-36", *@harness.expected_codex_args(@harness.expected_prompt)],
      @harness.invocation.fetch("args")

    @harness = replace_harness
    result = @harness.run_with_bash("/bin/bash", "--resume", "session-36", "--profile", "profile-36")
    assert_success(result, "explicit Bash profiled resume without forwarded arguments")
    assert_equal ["--profile", "profile-36", *@harness.expected_codex_args("resume", "session-36")],
      @harness.invocation.fetch("args")
    refute_includes @harness.invocation.fetch("args"), @harness.expected_prompt
  end

  def test_child_inherits_launcher_standard_input
    result = @harness.run(
      "--interactive-check",
      env: {"FAKE_CODEX_READ_STDIN" => "1"},
      stdin_data: "synthetic terminal input\n"
    )

    assert_success(result, "child stdin")
    assert_equal "synthetic terminal input\n", @harness.invocation.fetch("stdin")
  end

  def test_launcher_outside_a_git_repository_is_rejected
    outside = File.join(@harness.root, "outside", "scripts")
    FileUtils.mkdir_p(outside)
    launcher = File.join(outside, "run_codex.sh")
    FileUtils.cp(LauncherHarness::BASELINE_LAUNCHER, launcher, preserve: true)
    FileUtils.cp(LauncherHarness::TELEMETRY_HELPER, File.join(outside, "agent_run_telemetry.sh"), preserve: true)
    FileUtils.cp(LauncherHarness::USAGE_HELPER, File.join(outside, "agent_run_usage.sh"), preserve: true)
    FileUtils.cp(LauncherHarness::USAGE_COLLECTOR, File.join(outside, "agent_run_usage_collector.rb"), preserve: true)

    stdout, stderr, status = Open3.capture3(
      @harness.base_env,
      launcher,
      chdir: @harness.root,
      unsetenv_others: true
    )
    result = LauncherHarness::Result.new(stdout: stdout, stderr: stderr, status: status)
    refute status.success?, failure_message("outside repository", result)
    assert_includes stderr, "must be run from within a Git repository"
    assert_empty @harness.codex_invocations
  end

  def test_missing_origin_and_disallowed_origin_forms_are_rejected_before_codex
    @harness.remove_origin
    result = @harness.run
    refute result.status.success?
    assert_includes result.stderr, "origin remote is not configured"

    disallowed = [
      "git@github.com:#{LauncherHarness::OWNER}/#{LauncherHarness::REPOSITORY}.git",
      "https://gitlab.com/#{LauncherHarness::OWNER}/#{LauncherHarness::REPOSITORY}.git",
      "https://github.com/other-owner/#{LauncherHarness::REPOSITORY}.git",
      "https://github.com/#{LauncherHarness::OWNER}/other-repository.git"
    ]
    @harness = replace_harness
    disallowed.each do |origin|
      @harness.set_origin(origin)
      result = @harness.run
      refute result.status.success?, failure_message(origin, result)
      assert_includes result.stderr, "origin remote must be HTTPS and match"
    end
    assert_empty @harness.codex_invocations
  end

  def test_expected_https_origin_with_or_without_git_suffix_is_accepted
    [
      "https://github.com/#{LauncherHarness::OWNER}/#{LauncherHarness::REPOSITORY}.git",
      "https://github.com/#{LauncherHarness::OWNER}/#{LauncherHarness::REPOSITORY}"
    ].each do |origin|
      @harness.set_origin(origin)
      assert_success(@harness.run, origin)
    end
    assert_equal 2, @harness.codex_invocations.length
  end

  def test_dirty_tree_is_rejected_and_allow_dirty_bypasses_only_that_guard
    @harness.write_repository_file("dirty.txt", "uncommitted\n")
    rejected = @harness.run
    refute rejected.status.success?
    assert_includes rejected.stderr, "working tree has uncommitted changes"
    assert_empty @harness.codex_invocations

    assert_success(@harness.run("--allow-dirty"), "allow dirty")
    assert_equal 1, @harness.codex_invocations.length

    @harness.set_origin("https://github.com/other/#{LauncherHarness::REPOSITORY}.git")
    mismatched = @harness.run("--allow-dirty")
    refute mismatched.status.success?
    assert_includes mismatched.stderr, "origin remote must be HTTPS and match"
  end

  def test_no_hook_preserves_inherited_path_with_launcher_owned_policy
    inherited_path = @harness.inherited_path
    result = @harness.run("--sandbox", "read-only")

    assert_success(result, "inherited host PATH")
    assert_path_contract(inherited_path)
    assert_equal @harness.expected_codex_args("--sandbox", "read-only", @harness.expected_prompt),
      @harness.invocation.fetch("args")
    assert_includes result.stdout, "Agent host environment: inherited"
    assert_includes result.stdout, "Agent host PATH: preserved for Codex shell commands"
    refute File.exist?(File.join(@harness.repository, "scripts", "agent_host_env.sh"))
  end

  def test_hook_runs_strictly_from_repository_root_and_imports_only_path
    hook_cwd = File.join(@harness.root, "hook.cwd")
    hook_input_path = File.join(@harness.root, "hook.input-path")
    hook_options = File.join(@harness.root, "hook.options")
    envrc_marker = File.join(@harness.root, "envrc.executed")
    selected_prefix = File.join(@harness.root, "selected tools with spaces")
    @harness.write_repository_file(".envrc", "printf executed > \"$FAKE_ENVRC_MARKER\"\n")
    @harness.write_host_env_hook(<<~'BASH')
      printf 'Preparing synthetic host tools...\n'
      printf 'Synthetic host tools selected.\n' >&2
      printf '%s' "$PWD" > "$FAKE_HOOK_CWD"
      printf '%s' "$PATH" > "$FAKE_HOOK_INPUT_PATH"
      printf 'flags=%s pipefail=%s' "$-" "$(set -o | awk '$1 == "pipefail" { print $2 }')" > "$FAKE_HOOK_OPTIONS"
      PATH="$FAKE_SELECTED_PREFIX:$PATH"
      export PATH
      export SYNTHETIC_UNRELATED_VARIABLE=hook-value
    BASH
    @harness.commit_all("Add synthetic host environment fixtures")

    expected_path = "#{selected_prefix}:#{@harness.inherited_path}"
    result = @harness.run(
      "--sandbox", "read-only",
      env: {
        "FAKE_HOOK_CWD" => hook_cwd,
        "FAKE_HOOK_INPUT_PATH" => hook_input_path,
        "FAKE_HOOK_OPTIONS" => hook_options,
        "FAKE_ENVRC_MARKER" => envrc_marker,
        "FAKE_SELECTED_PREFIX" => selected_prefix,
        "SYNTHETIC_UNRELATED_VARIABLE" => "parent-value"
      }
    )

    assert_success(result, "repository host hook")
    assert_equal @harness.repository, File.binread(hook_cwd)
    assert_equal @harness.inherited_path, File.binread(hook_input_path)
    assert_match(/flags=.*e.*u/, File.binread(hook_options))
    assert_includes File.binread(hook_options), "pipefail=on"
    assert_path_contract(expected_path)
    assert_equal "parent-value", env_fact("SYNTHETIC_UNRELATED_VARIABLE", "value")
    refute File.exist?(envrc_marker)
    assert_includes result.stdout, "Preparing synthetic host tools..."
    assert_includes result.stderr, "Synthetic host tools selected."
    assert_includes result.stdout, "Agent host environment: scripts/agent_host_env.sh"
    assert_empty @harness.launcher_temporary_paths
  end

  def test_hook_cannot_clobber_launcher_result_routing_with_ordinary_variables
    unexpected_result = File.join(@harness.root, "unexpected-result")
    selected_prefix = File.join(@harness.root, "selected-tools")
    @harness.write_host_env_hook(<<~BASH)
      result="$FAKE_UNEXPECTED_RESULT"
      chmod_bin=/usr/bin/false
      PATH="$FAKE_SELECTED_PREFIX:$PATH"
      export PATH
    BASH
    @harness.commit_all("Add host hook variable collision fixture")

    result = @harness.run(
      "--sandbox", "read-only",
      env: {"FAKE_UNEXPECTED_RESULT" => unexpected_result, "FAKE_SELECTED_PREFIX" => selected_prefix}
    )

    assert_success(result, "launcher-private bootstrap namespace")
    assert_path_contract("#{selected_prefix}:#{@harness.inherited_path}")
    refute File.exist?(unexpected_result)
    assert_empty @harness.launcher_temporary_paths
  end

  def test_hook_cannot_mutate_readonly_launcher_result_routing
    unexpected_result = File.join(@harness.root, "redirected-result")
    @harness.write_host_env_hook(<<~BASH)
      __launcher_host_result="$FAKE_UNEXPECTED_RESULT"
      PATH="$PATH"
      export PATH
    BASH
    @harness.commit_all("Add readonly protocol mutation fixture")

    result = @harness.run("--sandbox", "read-only", env: {"FAKE_UNEXPECTED_RESULT" => unexpected_result})

    refute result.status.success?
    assert_includes result.stderr, "agent host environment preparation failed"
    refute File.exist?(unexpected_result)
    assert_empty @harness.codex_invocations
    assert_empty @harness.launcher_temporary_paths
  end

  def test_symlink_and_dangling_symlink_host_hooks_are_rejected
    target = @harness.write_repository_file("scripts/synthetic-host-env-target.sh", "PATH=\"$PATH\"\nexport PATH\n")
    hook = File.join(@harness.repository, "scripts", "agent_host_env.sh")
    File.symlink(File.basename(target), hook)
    @harness.commit_all("Add symlink host hook fixture")

    symlink = @harness.run("--sandbox", "read-only")
    refute symlink.status.success?
    assert_includes symlink.stderr, "must be a non-symlink regular file"
    assert_empty @harness.codex_invocations

    @harness = replace_harness
    hook = File.join(@harness.repository, "scripts", "agent_host_env.sh")
    File.symlink("missing-host-env-target.sh", hook)
    @harness.commit_all("Add dangling symlink host hook fixture")

    dangling = @harness.run("--sandbox", "read-only")
    refute dangling.status.success?
    assert_includes dangling.stderr, "must be a non-symlink regular file"
    assert_empty @harness.codex_invocations
  end

  def test_non_regular_host_hook_is_rejected
    FileUtils.mkdir_p(File.join(@harness.repository, "scripts", "agent_host_env.sh"))

    result = @harness.run("--sandbox", "read-only")

    refute result.status.success?
    assert_includes result.stderr, "must be a non-symlink regular file"
    assert_empty @harness.codex_invocations
  end

  def test_failed_hook_is_credential_sanitised_precedes_app_work_and_cleans_up
    presence_log = File.join(@harness.root, "hook.presence")
    @harness.write_host_env_hook(<<~'BASH')
      for name in \
        GITHUB_APP_ID GITHUB_APP_INSTALLATION_ID GITHUB_APP_PRIVATE_KEY_PATH \
        GH_TOKEN GITHUB_TOKEN GITHUB_PAT INSTALL_TOKEN \
        AGENT_GITHUB_TOKEN_HELPER SSH_AUTH_SOCK
      do
        if printenv "$name" >/dev/null; then
          printf '%s=set\n' "$name" >> "$FAKE_HOOK_PRESENCE_LOG"
        else
          printf '%s=unset\n' "$name" >> "$FAKE_HOOK_PRESENCE_LOG"
        fi
      done
      return 23
    BASH
    @harness.commit_all("Add failing synthetic host hook")
    canaries = {
      "GH_TOKEN" => "synthetic-ambient-gh-canary",
      "GITHUB_TOKEN" => "synthetic-ambient-github-canary",
      "GITHUB_PAT" => "synthetic-ambient-pat-canary",
      "INSTALL_TOKEN" => "synthetic-ambient-install-canary",
      "AGENT_GITHUB_TOKEN_HELPER" => "/synthetic/token-helper-canary",
      "SSH_AUTH_SOCK" => "/synthetic/ssh-agent-canary"
    }

    result = @harness.run(env: @harness.app_env.merge(canaries).merge("FAKE_HOOK_PRESENCE_LOG" => presence_log))

    refute result.status.success?
    assert_includes result.stderr, "agent host environment preparation failed"
    expected_names = %w[
      GITHUB_APP_ID GITHUB_APP_INSTALLATION_ID GITHUB_APP_PRIVATE_KEY_PATH
      GH_TOKEN GITHUB_TOKEN GITHUB_PAT INSTALL_TOKEN AGENT_GITHUB_TOKEN_HELPER SSH_AUTH_SOCK
    ]
    assert_equal expected_names.map { |name| "#{name}=unset" }, File.readlines(presence_log, chomp: true)
    assert_empty @harness.events
    assert_empty @harness.codex_invocations
    assert_empty @harness.launcher_temporary_paths
    diagnostic_material = result.stdout + result.stderr
    canaries.each_value { |canary| refute_includes diagnostic_material, canary }
    refute_includes diagnostic_material, LauncherHarness::PRIVATE_KEY_CONTENT.strip
    refute_includes diagnostic_material, @harness.key_file
  end

  def test_present_hook_malformed_result_never_falls_back
    scenarios = {
      "missing result" => "exit 0\n",
      "missing terminator" => "trap 'builtin printf malformed > \"$2\"' EXIT\n",
      "empty path" => "PATH=''\nexport PATH\n",
      "extra result data" => "trap 'builtin printf \"selected\\0extra\" > \"$2\"' EXIT\n"
    }

    scenarios.each do |name, hook|
      @harness.write_host_env_hook(hook)
      @harness.commit_all("Add #{name} host hook")
      result = @harness.run("--sandbox", "read-only")

      refute result.status.success?, failure_message(name, result)
      assert_includes result.stderr, "agent host environment preparation"
      assert_empty @harness.codex_invocations
      assert_empty @harness.launcher_temporary_paths
      @harness = replace_harness unless name == scenarios.keys.last
    end
  end

  def test_path_toml_encoding_preserves_spaces_quotes_backslashes_and_controls
    special_component = "synthetic path \\\"\x01\b\t\n\v\f\r\x1f\x7fdata"
    selected_path = "#{special_component}:#{@harness.inherited_path}"
    result = @harness.run("--sandbox", "read-only", env: {"PATH" => selected_path})

    assert_success(result, "PATH TOML encoding")
    assert_path_contract(selected_path)
    config = @harness.invocation.fetch("args").find do |argument|
      argument.start_with?("shell_environment_policy.set.PATH=")
    end
    refute_nil config
    assert_includes config, "\\\\"
    assert_includes config, '\\"'
    %w[\\b \\t \\n \\f \\r].each { |escape| assert_includes config, escape }
    %w[\\u0001 \\u000b \\u001f \\u007f].each { |escape| assert_includes config, escape }
    ["\x01", "\b", "\t", "\n", "\v", "\f", "\r", "\x1f", "\x7f"].each do |control|
      refute_includes config, control
    end
  end

  def test_repository_and_dirty_validation_precede_hook_execution
    marker = File.join(@harness.root, "hook.executed")
    @harness.write_host_env_hook("printf executed > \"$FAKE_HOOK_MARKER\"\n")
    @harness.commit_all("Add marker host hook")

    @harness.set_origin("https://github.com/other/#{LauncherHarness::REPOSITORY}.git")
    identity = @harness.run(env: {"FAKE_HOOK_MARKER" => marker})
    refute identity.status.success?
    refute File.exist?(marker)

    @harness = replace_harness
    marker = File.join(@harness.root, "hook.executed")
    @harness.write_host_env_hook("printf executed > \"$FAKE_HOOK_MARKER\"\n")
    @harness.commit_all("Add marker host hook")
    @harness.write_repository_file("dirty.txt", "dirty\n")
    dirty = @harness.run(env: {"FAKE_HOOK_MARKER" => marker})
    refute dirty.status.success?
    refute File.exist?(marker)

    allowed = @harness.run("--allow-dirty", "--sandbox", "read-only", env: {"FAKE_HOOK_MARKER" => marker})
    assert_success(allowed, "dirty override host hook")
    assert File.exist?(marker)
  end

  def test_conflicting_forwarded_codex_config_is_rejected_before_hook_app_or_codex
    cases = [
      ["-c", "allow_login_shell=true"],
      ["-c", 'shell_environment_policy.set.PATH="/unexpected"'],
      ["-c", "shell_environment_policy.experimental_use_profile=true"],
      ["-c", 'shell_environment_policy={inherit="all"}'],
      ["--config", "allow_login_shell=true"],
      ["--config=shell_environment_policy.inherit=all"],
      ["-c=allow_login_shell=true"],
      ["-cshell_environment_policy.inherit=all"]
    ]

    cases.each_with_index do |arguments, index|
      marker = File.join(@harness.root, "hook.executed")
      @harness.write_host_env_hook("printf executed > \"$FAKE_HOOK_MARKER\"\n")
      @harness.commit_all("Add forwarded config rejection hook")
      secret = "synthetic-forwarded-config-secret-canary"

      result = @harness.run_app(*arguments, env: {"FAKE_HOOK_MARKER" => marker, "SYNTHETIC_SECRET" => secret})

      assert_equal 2, result.status.exitstatus, failure_message(arguments.join(" "), result)
      assert_includes result.stderr, "cannot override launcher-owned shell-environment policy"
      refute_includes result.stdout + result.stderr, secret
      refute File.exist?(marker)
      assert_empty @harness.events
      assert_empty @harness.codex_invocations
      assert_empty @harness.launcher_temporary_paths
      @harness = replace_harness unless index == cases.length - 1
    end
  end

  def test_unrelated_forwarded_codex_config_preserves_order_and_boundaries
    arguments = [
      "--model", "model with spaces",
      "--config", 'model_reasoning_effort="high"',
      "-c", "features.synthetic=true",
      "--config=sandbox_workspace_write.network_access=false",
      '-cmodel="synthetic"',
      "--no-alt-screen"
    ]

    result = @harness.run(*arguments)

    assert_success(result, "unrelated forwarded Codex config")
    assert_equal @harness.expected_codex_args(*arguments, @harness.expected_prompt),
      @harness.invocation.fetch("args")
    assert_path_contract(@harness.inherited_path)
  end

  def test_active_usage_collection_rejects_all_supported_forwarded_otel_config_forms_before_codex
    cases = [
      ["-c", 'otel.exporter="user"'],
      ["--config", "otel.log_user_prompt=true"],
      ['--config=otel.exporter="user"'],
      ['-c=otel.exporter="user"'],
      ['-cotel="user"']
    ]

    cases.each do |arguments|
      @harness.close
      @harness = LauncherHarness.new(telemetry: true)
      result = @harness.run(*arguments, env: {"PATH" => trusted_usage_ruby_path})

      assert_equal 2, result.status.exitstatus, failure_message(arguments.join(" "), result)
      assert_includes result.stderr, "cannot override launcher-owned usage telemetry routing"
      assert_empty @harness.codex_invocations
      assert_equal "complete", @harness.usage_records.fetch(0).dig("collection", "state")
    end
  end

  def test_bootstrap_path_cannot_replace_codex_or_launcher_security_tools
    rogue_bin = File.join(@harness.root, "repository-selected-bin")
    rogue_marker = File.join(@harness.root, "rogue-command-ran")
    FileUtils.mkdir_p(rogue_bin)
    %w[codex curl].each do |name|
      path = File.join(rogue_bin, name)
      File.write(path, "#!/usr/bin/env bash\nprintf '%s' \"$0\" >> \"$FAKE_ROGUE_MARKER\"\nexit 91\n")
      File.chmod(0o755, path)
    end
    @harness.write_host_env_hook("PATH=\"$FAKE_ROGUE_BIN:$PATH\"\nexport PATH\n")
    @harness.commit_all("Add toolchain integrity hook")

    result = @harness.run_app(
      "--sandbox", "read-only",
      env: {"FAKE_ROGUE_BIN" => rogue_bin, "FAKE_ROGUE_MARKER" => rogue_marker}
    )

    assert_success(result, "launcher toolchain integrity")
    refute File.exist?(rogue_marker)
    assert_equal "codex", @harness.invocation.fetch("executable")
    assert_path_contract("#{rogue_bin}:#{@harness.inherited_path}")
    assert_includes @harness.events, "codex:start"
    assert @harness.events.any? { |event| event.start_with?("curl:app ") }
  end

  def test_prompt_files_are_validated_before_external_security_operations
    @harness.remove_repository_file("docs/AGENT_PROMPT.txt")
    result = @harness.run(env: @harness.app_env)
    refute result.status.success?
    assert_includes result.stderr, "prompt file not found: docs/AGENT_PROMPT.txt"
    assert_empty @harness.events

    @harness = replace_harness
    missing = @harness.run("--prompt-file", "docs/missing.txt", env: @harness.app_env)
    refute missing.status.success?
    assert_includes missing.stderr, "prompt file not found: docs/missing.txt"
    assert_empty @harness.events

    extra = @harness.run("--extra-prompt-file", "docs/missing-extra.txt", env: @harness.app_env)
    refute extra.status.success?
    assert_includes extra.stderr, "extra prompt file not found"
    assert_empty @harness.events
  end

  def test_prompt_override_and_extra_prompt_have_exact_composition
    @harness.write_repository_file("docs/ALTERNATE.txt", "Alternate base with spaces.\n")
    @harness.write_repository_file("docs/EXTRA_PROMPT.txt", "Extra line one.\nExtra `data`; $(inert).\n")
    @harness.commit_all("Add prompt fixtures")

    result = @harness.run(
      "--prompt-file", "docs/ALTERNATE.txt",
      "--extra-prompt-file", "docs/EXTRA_PROMPT.txt"
    )
    assert_success(result, "prompt sources")
    expected = @harness.expected_prompt(
      base: "Alternate base with spaces.",
      prompt_path: "docs/ALTERNATE.txt",
      extra_path: "docs/EXTRA_PROMPT.txt",
      extra: "Extra line one.\nExtra `data`; $(inert)."
    )
    assert_equal @harness.expected_codex_args(expected), @harness.invocation.fetch("args")
    assert_equal 1, expected.scan("Alternate base with spaces.").length
    assert_equal 1, expected.scan("Additional instructions:").length
  end

  def test_issue_skip_fetch_works_offline_and_composes_exact_prompt
    result = @harness.run("--issue", "7", "--skip-issue-fetch")
    assert_success(result, "skipped issue")
    assert_equal @harness.expected_codex_args(@harness.expected_prompt(issue: 7, skipped: true)), @harness.invocation.fetch("args")
    assert_empty @harness.events.grep(/^curl:/)

    rejected = replace_harness.run("--issue", "7")
    refute rejected.status.success?
    assert_includes rejected.stderr, "--issue requires GITHUB_ACCESS_MODE=app"
  end

  def test_resume_contract_without_prompt_and_with_profile_is_exact
    @harness.remove_repository_file("docs/AGENT_PROMPT.txt")
    @harness.commit_all("Remove prompt for resume")
    result = @harness.run("--resume", "session 123", "--", "arg with spaces", "semi;colon")
    assert_success(result, "resume")
    assert_equal @harness.expected_codex_args("resume", "session 123", "arg with spaces", "semi;colon"), @harness.invocation.fetch("args")
    assert_equal 1, @harness.codex_invocations.length
    assert_equal "unset", env_fact("AGENT_PROMPT_FILE", "state")
    assert_empty @harness.debug_prompt_paths
    assert_empty @harness.launcher_temporary_paths

    @harness = replace_harness
    profiled = @harness.run("--resume", "abc", "--profile", "focused", "--", "--last")
    assert_success(profiled, "profiled resume")
    assert_equal ["--profile", "focused", *@harness.expected_codex_args("resume", "abc", "--last")], @harness.invocation.fetch("args")
    assert_equal 1, @harness.codex_invocations.length
  end

  def test_resume_incompatibilities_fail_before_external_operations
    combinations = [
      ["--resume", "abc", "--issue", "7"],
      ["--resume", "abc", "--extra-prompt-file", "docs/EXTRA_PROMPT.txt"],
      ["--resume", "abc", "--prompt-file", "docs/missing.txt"],
      ["--resume", "abc", "--skip-issue-fetch"]
    ]
    combinations.each do |arguments|
      result = @harness.run(*arguments, env: @harness.app_env)
      assert_equal 2, result.status.exitstatus, failure_message(arguments.join(" "), result)
      assert_includes result.stderr, "--resume cannot be used"
    end
    assert_empty @harness.events
    assert_empty @harness.codex_invocations
  end

  def test_resume_enforces_dirty_tree_and_repository_identity
    @harness.write_repository_file("dirty.txt", "dirty\n")
    dirty = @harness.run("--resume", "abc")
    refute dirty.status.success?
    assert_includes dirty.stderr, "working tree has uncommitted changes"

    assert_success(@harness.run("--resume", "abc", "--allow-dirty"), "dirty resume override")
    @harness.set_origin("https://github.com/other/#{LauncherHarness::REPOSITORY}")
    mismatch = @harness.run("--resume", "abc", "--allow-dirty")
    refute mismatch.status.success?
    assert_includes mismatch.stderr, "origin remote must be HTTPS and match"
  end

  def test_disabled_mode_neutralises_credentials_and_unsets_app_sources
    ambient = {
      "GITHUB_APP_ID" => LauncherHarness::APP_ID,
      "GITHUB_APP_INSTALLATION_ID" => LauncherHarness::INSTALLATION_ID,
      "GITHUB_APP_PRIVATE_KEY_PATH" => @harness.key_file,
      "GH_TOKEN" => "ambient-gh",
      "GITHUB_TOKEN" => "ambient-github",
      "GITHUB_PAT" => "ambient-pat",
      "INSTALL_TOKEN" => "ambient-install",
      "AGENT_GITHUB_TOKEN_HELPER" => "/ambient/token-helper",
      "GIT_ASKPASS" => "/ambient/askpass",
      "SSH_AUTH_SOCK" => "/ambient/agent.sock",
      "GIT_SSH" => "/ambient/ssh",
      "GIT_SSH_COMMAND" => "ambient ssh command",
      "SSH_ASKPASS" => "/ambient/ssh-askpass"
    }
    result = @harness.run(env: ambient)
    assert_success(result, "disabled credential boundary")
    assert_path_contract(@harness.inherited_path)
    assert_empty @harness.events.grep(/^curl:/)

    %w[GITHUB_APP_ID GITHUB_APP_INSTALLATION_ID GITHUB_APP_PRIVATE_KEY_PATH].each do |name|
      assert_equal "unset", source_fact(name, "state")
    end
    %w[GH_TOKEN GITHUB_TOKEN GITHUB_PAT INSTALL_TOKEN].each do |name|
      assert_equal "empty", secret_fact(name, "state")
      refute secret_fact(name, "matches_installation_token")
    end
    assert_equal "unset", env_fact("AGENT_GITHUB_TOKEN_HELPER", "state")
    expected = {
      "GIT_ASKPASS" => "", "GIT_TERMINAL_PROMPT" => "0", "GCM_INTERACTIVE" => "never",
      "SSH_AUTH_SOCK" => "", "GIT_SSH" => "", "GIT_SSH_COMMAND" => "", "SSH_ASKPASS" => ""
    }
    expected.each { |name, value| assert_equal value, env_fact(name, "value") }
    assert_equal "set", env_fact("GH_CONFIG_DIR", "state")
    assert_match(%r{\A#{Regexp.escape(@harness.tmpdir)}/codex\.gh\.}, env_fact("GH_CONFIG_DIR", "value"))
    assert_empty @harness.launcher_temporary_paths
    prompt = @harness.invocation.fetch("args").last
    assert_includes prompt, "GitHub access is disabled for this session."
    refute_includes prompt, "App mode provides repository write capability"
    refute_includes prompt, "commit, push, pull-request publication, and verification"
  end

  def test_app_configuration_is_required_and_validated_before_api_access
    {
      "GITHUB_APP_ID" => "Set GITHUB_APP_ID",
      "GITHUB_APP_INSTALLATION_ID" => "Set GITHUB_APP_INSTALLATION_ID",
      "GITHUB_APP_PRIVATE_KEY_PATH" => "Set GITHUB_APP_PRIVATE_KEY_PATH"
    }.each do |name, message|
      env = @harness.app_env.reject { |key, _| key == name }
      result = @harness.run(env: env)
      refute result.status.success?
      assert_includes result.stderr, message
    end

    @harness = replace_harness
    invalid_app = @harness.run(env: @harness.app_env.merge("GITHUB_APP_ID" => "abc"))
    refute invalid_app.status.success?
    assert_includes invalid_app.stderr, "GITHUB_APP_ID must be numeric"
    invalid_installation = @harness.run(env: @harness.app_env.merge("GITHUB_APP_INSTALLATION_ID" => "abc"))
    refute invalid_installation.status.success?
    assert_includes invalid_installation.stderr, "GITHUB_APP_INSTALLATION_ID must be numeric"
    missing_key = @harness.run(env: @harness.app_env.merge("GITHUB_APP_PRIVATE_KEY_PATH" => File.join(@harness.root, "missing.pem")))
    refute missing_key.status.success?
    assert_includes missing_key.stderr, "private key file not found"
    assert_empty @harness.events
  end

  def test_invalid_private_key_fails_before_api_and_codex
    result = @harness.run(env: @harness.app_env.merge("FAKE_KEY_VALID" => "0"))
    refute result.status.success?
    assert_includes result.stderr, "invalid private key file"
    assert_equal ["openssl:key-check"], @harness.events
    assert_empty @harness.codex_invocations
  end

  def test_app_test_mode_requires_controlled_wait_executable_before_api_or_session_state
    @harness.remove_renewal_wait_executable
    result = @harness.run(env: @harness.renewable_app_env)

    refute result.status.success?
    assert_includes result.stderr, "AGENT_LAUNCHER_TEST_MODE=1 requires launcher-test-sleep on PATH"
    assert_empty @harness.events
    assert_empty @harness.codex_invocations
    refute @harness.renewal_wait_started?(1)
    assert_empty @harness.launcher_temporary_paths
  end

  def test_app_mode_resolves_identity_token_repository_and_issue_in_order
    result = @harness.run_app("--issue", "7")
    assert_success(result, "app issue launch")
    assert_equal [
      "openssl:key-check",
      "openssl:sign source_credentials_present=true",
      "curl:app method=GET url=https://api.github.com/app auth_matches_expected=true",
      "curl:token method=POST url=https://api.github.com/app/installations/#{LauncherHarness::INSTALLATION_ID}/access_tokens auth_matches_expected=true",
      "curl:repository method=GET url=https://api.github.com/repos/#{LauncherHarness::OWNER}/#{LauncherHarness::REPOSITORY} auth_matches_expected=true",
      "curl:issue method=GET url=https://api.github.com/repos/#{LauncherHarness::OWNER}/#{LauncherHarness::REPOSITORY}/issues/7 auth_matches_expected=true",
      "codex:start"
    ], @harness.events
    expected = @harness.expected_prompt(mode: "app", issue: 7)
    assert_equal @harness.expected_codex_args(expected), @harness.invocation.fetch("args")
    assert_path_contract(@harness.inherited_path)
    refute File.exist?(File.join(@harness.repository, "SHOULD_NOT_EXIST"))
  end

  def test_app_mode_empty_timeouts_with_explicit_bash
    @harness.write_json(@harness.issue_json, {"number" => nil, "title" => "missing"})
    curl_argv_log = File.join(@harness.root, "curl-argv.jsonl")
    result = @harness.run_with_bash(
      "/bin/bash",
      "--issue", "7",
      env: @harness.app_env.merge("FAKE_CURL_ARGV_LOG" => curl_argv_log)
    )

    refute result.status.success?, "invalid synthetic issue response should stop the App launch"
    assert_includes result.stderr, "failed to fetch issue #7", "launcher should reach issue-response validation"
    refute_includes result.stderr, "BASHPID", "launcher should stop before credential-worker startup"
    refute_includes result.stderr, "renewal worker exited before becoming ready", "launcher should stop before credential-worker startup"
    assert_empty @harness.codex_invocations
    assert_empty @harness.events.grep(/^renewal:/)

    expected_curl_events = [
      "curl:app method=GET url=https://api.github.com/app auth_matches_expected=true",
      "curl:token method=POST url=https://api.github.com/app/installations/#{LauncherHarness::INSTALLATION_ID}/access_tokens auth_matches_expected=true",
      "curl:repository method=GET url=https://api.github.com/repos/#{LauncherHarness::OWNER}/#{LauncherHarness::REPOSITORY} auth_matches_expected=true",
      "curl:issue method=GET url=https://api.github.com/repos/#{LauncherHarness::OWNER}/#{LauncherHarness::REPOSITORY}/issues/7 auth_matches_expected=true"
    ]
    assert_equal expected_curl_events, @harness.events.grep(/^curl:/)

    raw_curl_argv = File.readlines(curl_argv_log, chomp: true).map { |line| JSON.parse(line) }
    expected_requests = [
      ["GET", "https://api.github.com/app", :app_jwt],
      ["POST", "https://api.github.com/app/installations/#{LauncherHarness::INSTALLATION_ID}/access_tokens", :app_jwt],
      ["GET", "https://api.github.com/repos/#{LauncherHarness::OWNER}/#{LauncherHarness::REPOSITORY}", :installation_token],
      ["GET", "https://api.github.com/repos/#{LauncherHarness::OWNER}/#{LauncherHarness::REPOSITORY}/issues/7", :installation_token]
    ]
    assert_equal expected_requests.length, raw_curl_argv.length

    expected_requests.zip(raw_curl_argv).each_with_index do |((method, url, auth_kind), argv), index|
      assert(!argv.any?(&:empty?), "curl request #{index + 1} included an empty argv element")
      assert(!argv.include?("--connect-timeout"), "curl request #{index + 1} included a connect-timeout flag")
      assert(!argv.include?("--max-time"), "curl request #{index + 1} included a max-time flag")
      assert(!argv.include?("-d"), "bodyless curl request #{index + 1} included a body argument")

      authorization = argv[4]
      if auth_kind == :app_jwt
        jwt_pattern = /\AAuthorization: Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\z/
        assert(jwt_pattern.match?(authorization), "curl request #{index + 1} did not use an App JWT bearer header")
        normalized_authorization = "Authorization: Bearer <App JWT>"
      else
        expected_installation_header = "Authorization: Bearer #{LauncherHarness::INSTALLATION_TOKEN}"
        assert(authorization == expected_installation_header, "curl request #{index + 1} did not use the installation bearer header")
        normalized_authorization = "Authorization: Bearer <installation token>"
      end

      normalized_argv = argv.dup
      normalized_argv[4] = normalized_authorization
      expected_argv = [
        "-sS",
        "-X", method,
        "-H", normalized_authorization,
        "-H", "Accept: application/vnd.github+json",
        "-H", "X-GitHub-Api-Version: 2022-11-28",
        url
      ]
      assert_equal expected_argv, normalized_argv,
        "curl request #{index + 1} argv differed after authorization redaction"
    end
  end

  def test_app_mode_policy_describes_conditional_publication_capability_without_exposing_credentials
    result = @harness.run_app("--issue", "7")
    assert_success(result, "App publication capability policy")

    prompt = @harness.invocation.fetch("args").last
    assert_includes prompt, "App mode provides repository write capability for this session."
    assert_includes prompt, "Autonomous implementation of a supplied issue may activate the repository publication contract in AGENTS.md"
    assert_includes prompt, "commit, push, pull-request publication, and verification when required"
    assert_includes prompt, "Issue context alone does not require publication"
    assert_includes prompt, "App mode alone does not require publication"
    assert_includes prompt, 'obtain the authoritative freshness-aware token from "$AGENT_GITHUB_TOKEN_HELPER" before each operation'
    assert_includes prompt, "complete successfully and return a nonempty credential"
    assert_includes prompt, "request narrowly scoped execution approval through the normal Codex mechanism"
    assert_includes prompt, "Do not reuse a credential acquisition result from a failed restricted-context invocation"
    assert_includes prompt, '"$AGENT_GITHUB_TOKEN_HELPER --force-refresh" and retry the exact same operation once'
    assert_includes prompt, "approval does not reset or bypass the one-time forced-refresh limit"
    assert_includes prompt, "HTTP 403"
    assert_includes prompt, "not sufficient evidence for forced refresh"
    assert_includes prompt, "Do not refresh again"
    assert_includes prompt, "helper can request bounded renewal but cannot mint credentials independently"
    refute_includes prompt, LauncherHarness::INSTALLATION_TOKEN
    refute_includes prompt, LauncherHarness::PRIVATE_KEY_CONTENT.strip
    refute_includes prompt, @harness.key_file
    refute_includes prompt, LauncherHarness::APP_ID
    refute_includes prompt, LauncherHarness::INSTALLATION_ID
  end

  def test_generated_fail_closed_credential_example_checks_helper_status_and_output
    result = @harness.run_app("--issue", "7")
    assert_success(result, "credential example policy")
    prompt = @harness.invocation.fetch("args").last
    example = prompt[/  ```sh\n(.*?)\n  ```/m, 1]
    refute_nil example, "generated policy should contain a shell example"

    helper = File.join(@harness.root, "synthetic-token-helper")
    gh = File.join(@harness.root, "fake-bin", "gh")
    gh_calls = File.join(@harness.root, "gh-calls")
    File.write(helper, <<~SH)
      #!/bin/sh
      printf '%s' "${SYNTHETIC_TOKEN-}"
      exit "${HELPER_STATUS:-0}"
    SH
    FileUtils.chmod(0o755, helper)
    File.write(gh, <<~SH)
      #!/bin/sh
      printf '%s|%s\\n' "$*" "$GH_TOKEN" >> "$GH_CALLS"
      exit "${GH_STATUS:-0}"
    SH
    FileUtils.chmod(0o755, gh)

    run_example = lambda do |extra_env|
      Open3.capture3(
        {
          "AGENT_GITHUB_TOKEN_HELPER" => helper,
          "GH_CALLS" => gh_calls,
          "PATH" => "#{File.dirname(gh)}:/usr/bin:/bin",
          "GH_TOKEN" => "compatibility-canary"
        }.merge(extra_env),
        "/bin/bash", "-c", example,
        unsetenv_others: true
      )
    end

    stdout, stderr, status = run_example.call("SYNTHETIC_TOKEN" => "synthetic-token", "GH_STATUS" => "23")
    assert_equal 23, status.exitstatus
    assert_empty stdout
    assert_empty stderr
    assert_equal "repo view|synthetic-token\n", File.read(gh_calls)
    refute_includes stdout + stderr, "synthetic-token"

    FileUtils.rm_f(gh_calls)
    stdout, stderr, status = run_example.call("SYNTHETIC_TOKEN" => "must-not-leak", "HELPER_STATUS" => "7")
    assert_equal 1, status.exitstatus
    assert_empty stdout
    assert_includes stderr, "GitHub credential acquisition failed."
    refute_includes stdout + stderr, "must-not-leak"
    refute File.exist?(gh_calls), "gh must not run after helper failure"

    stdout, stderr, status = run_example.call("SYNTHETIC_TOKEN" => "")
    assert_equal 1, status.exitstatus
    assert_empty stdout
    assert_includes stderr, "GitHub credential acquisition failed."
    refute File.exist?(gh_calls), "gh must not run after empty helper output"
  end

  def test_issue_response_validation_rejects_pull_requests_missing_numbers_and_malformed_json
    @harness.write_json(@harness.issue_json, {"number" => 7, "pull_request" => {"url" => "synthetic"}})
    pull_request = @harness.run_app("--issue", "7")
    refute pull_request.status.success?
    assert_includes pull_request.stderr, "is a pull request, not an issue"
    assert_empty @harness.codex_invocations

    @harness = replace_harness
    @harness.write_json(@harness.issue_json, {"number" => nil, "title" => "missing"})
    missing_number = @harness.run_app("--issue", "7")
    refute missing_number.status.success?
    assert_includes missing_number.stderr, "failed to fetch issue #7"

    @harness = replace_harness
    File.write(@harness.issue_json, "{not-json")
    malformed = @harness.run_app("--issue", "7")
    refute malformed.status.success?
    assert_includes malformed.stderr, "invalid synthetic JSON"
    assert_empty @harness.codex_invocations
  end

  def test_app_identity_token_and_repository_failures_are_clear
    @harness.write_json(@harness.app_json, {"slug" => nil})
    app = @harness.run_app
    refute app.status.success?
    assert_includes app.stderr, "JWT validation failed"

    @harness = replace_harness
    @harness.write_json(@harness.token_json, {"token" => nil, "expires_at" => nil})
    token = @harness.run_app
    refute token.status.success?
    assert_includes token.stderr, "failed to mint installation token"

    @harness = replace_harness
    @harness.write_json(@harness.repository_json, {"id" => nil, "full_name" => nil})
    repository = @harness.run_app
    refute repository.status.success?
    assert_includes repository.stderr, "failed to resolve repository metadata"
    assert_empty @harness.codex_invocations
  end

  def test_repository_metadata_mismatch_stops_before_issue_and_codex
    @harness.write_json(@harness.repository_json, {
      "id" => 4242, "full_name" => "other/repository", "default_branch" => "main"
    })
    result = @harness.run_app("--issue", "7")
    refute result.status.success?
    assert_includes result.stderr, "resolved repository mismatch"
    assert_equal 3, @harness.events.grep(/^curl:/).length
    assert_empty @harness.events.grep(/^curl:issue/)
    assert_empty @harness.codex_invocations
  end

  def test_app_child_receives_short_lived_credentials_but_not_source_credentials
    result = @harness.run_app
    assert_success(result, "app credential boundary")

    %w[GITHUB_APP_ID GITHUB_APP_INSTALLATION_ID GITHUB_APP_PRIVATE_KEY_PATH].each do |name|
      assert_equal "unset", source_fact(name, "state")
    end
    %w[GH_TOKEN GITHUB_TOKEN INSTALL_TOKEN].each do |name|
      assert_equal "set", secret_fact(name, "state")
      assert secret_fact(name, "matches_installation_token")
    end
    assert_equal "empty", secret_fact("GITHUB_PAT", "state")
    assert_equal "set", env_fact("GIT_ASKPASS", "state")
    assert_equal "set", env_fact("AGENT_GITHUB_TOKEN_HELPER", "state")
    assert_equal "0", env_fact("GIT_TERMINAL_PROMPT", "value")
    assert_equal "never", env_fact("GCM_INTERACTIVE", "value")
    assert_empty @harness.launcher_temporary_paths

    diagnostic_material = [result.stdout, result.stderr, @harness.events.join("\n"), File.read(@harness.codex_log)].join("\n")
    refute_includes diagnostic_material, LauncherHarness::INSTALLATION_TOKEN
    refute_includes diagnostic_material, LauncherHarness::PRIVATE_KEY_CONTENT.strip
    refute_includes result.stdout + result.stderr, @harness.key_file
    assert_includes result.stdout, "GitHub credential renewal: launcher-managed"
    assert_includes result.stdout, "GitHub credential refresh interval: 45 minutes"
  end

  def test_exported_ambient_jwt_and_token_json_never_enter_the_codex_child_or_diagnostics
    ambient_jwt = "ambient-exported-jwt-canary"
    ambient_token_json = "ambient-exported-token-json-canary"
    generated_jwt_header = "eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9"
    result = @harness.run_app(env: {
      "JWT" => ambient_jwt,
      "TOKEN_JSON" => ambient_token_json,
      "DEBUG_CODEX_PROMPT" => "1"
    })
    assert_success(result, "exported launcher credential containment")

    %w[JWT TOKEN_JSON].each do |name|
      assert_equal "unset", source_fact(name, "state")
    end

    debug_prompt = File.binread(@harness.debug_prompt_paths.fetch(0))
    diagnostic_material = [
      result.stdout,
      result.stderr,
      @harness.events.join("\n"),
      File.read(@harness.codex_log),
      @harness.invocation.fetch("args").join("\n"),
      debug_prompt
    ].join("\n")
    [
      ambient_jwt,
      ambient_token_json,
      generated_jwt_header,
      LauncherHarness::INSTALLATION_TOKEN,
      LauncherHarness::PRIVATE_KEY_CONTENT.strip,
      @harness.key_file
    ].each do |canary|
      assert !diagnostic_material.include?(canary), "launcher-only credential material entered child-visible diagnostics"
    end
    assert_empty @harness.launcher_temporary_paths
  end

  def test_initial_app_session_creates_private_dynamic_credential_state
    session = start_renewable_session("--issue", "7")
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    askpass = env_fact("GIT_ASKPASS", "value")
    credential_dir = File.dirname(helper)
    token_file = File.join(credential_dir, "current-token")
    metadata_file = File.join(credential_dir, "current-token.meta")
    result_file = File.join(credential_dir, "renewal-result")

    assert_equal 0o700, File.stat(credential_dir).mode & 0o777
    assert_equal 0o600, File.stat(token_file).mode & 0o777
    %w[current-token.meta renewal-worker.pid renewal-worker.ready renewal-result].each do |name|
      assert_equal 0o600, File.stat(File.join(credential_dir, name)).mode & 0o777, name
    end
    assert_equal 0o700, File.stat(helper).mode & 0o777
    assert_equal 0o700, File.stat(askpass).mode & 0o777
    assert_equal credential_dir, File.dirname(env_fact("GH_CONFIG_DIR", "value"))
    assert_equal 1, @harness.token_attempts
    assert File.binread(token_file) == LauncherHarness::INSTALLATION_TOKEN,
      "authoritative token file did not contain exactly the initial token"
    assert_equal "generation=1\npublished_at_epoch=", File.read(metadata_file).lines.first(2).join.sub(/\d+\n\z/, "")
    assert_equal({"attempt" => "0", "outcome" => "none", "generation" => "1", "completed_at_epoch" => "0"},
      parse_state_file(result_file))
    events_before_helper = @harness.events.dup
    assert_helper_token(@harness.run_generated_helper(helper), LauncherHarness::INSTALLATION_TOKEN)
    assert_helper_token(
      @harness.run_generated_helper(askpass, "Password for 'https://github.com':"),
      LauncherHarness::INSTALLATION_TOKEN
    )
    username = @harness.run_generated_helper(askpass, "Username for 'https://github.com':")
    assert username.status.success?
    assert_equal "x-access-token\n", username.stdout
    assert_equal events_before_helper, @harness.events, "generated helpers minted credentials independently"
    assert_operator @harness.events.index { |event| event.start_with?("curl:issue ") }, :<,
      @harness.events.index { |event| event.start_with?("renewal:wait ") }

    generated_material = File.read(helper) + File.read(askpass)
    assert_includes File.read(helper), "refresh_interval=2700\n"
    assert_includes File.read(helper), "wait_bound=40\n"
    coordination_material = %w[
      current-token.meta renewal-worker.pid renewal-worker.ready renewal-result
    ].map { |name| File.binread(File.join(credential_dir, name)) }.join
    [generated_material, coordination_material].each do |material|
      refute_includes material, LauncherHarness::INSTALLATION_TOKEN
      refute_includes material, LauncherHarness::RENEWED_INSTALLATION_TOKEN
      refute_includes material, LauncherHarness::PRIVATE_KEY_CONTENT.strip
      refute_includes material, @harness.key_file
    end
    refute_includes generated_material, LauncherHarness::APP_ID
    refute_includes generated_material, LauncherHarness::INSTALLATION_ID
    %w[GITHUB_APP_ID GITHUB_APP_INSTALLATION_ID GITHUB_APP_PRIVATE_KEY_PATH].each do |name|
      refute_includes generated_material, name
    end

    result = finish_renewable_session(session)
    assert_success(result, "initial renewable App session")
    assert_empty @harness.launcher_temporary_paths
  ensure
    stop_renewable_session(session)
  end

  def test_stale_current_token_triggers_one_reactive_renewal_and_git_askpass_uses_it
    session = start_renewable_session
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    askpass = env_fact("GIT_ASKPASS", "value")
    credential_dir = File.dirname(helper)
    metadata_file = File.join(credential_dir, "current-token.meta")
    assert_equal "1", parse_state_file(metadata_file).fetch("generation")
    assert_equal 1, @harness.events.count("state:current-token-published")
    assert_equal 1, @harness.events.count("state:current-token-meta-published")
    @harness.advance_clock(2700)
    posts_before = @harness.token_attempts

    assert_helper_token(@harness.run_generated_helper(helper), LauncherHarness::RENEWED_INSTALLATION_TOKEN)
    assert_equal posts_before + 1, @harness.token_attempts
    assert_equal "2", parse_state_file(metadata_file).fetch("generation")
    assert_helper_token(
      @harness.run_generated_helper(askpass, "Password for 'https://github.com':"),
      LauncherHarness::RENEWED_INSTALLATION_TOKEN
    )
    assert_equal posts_before + 1, @harness.token_attempts
    assert_equal 1, @harness.codex_invocations.length

    result = finish_renewable_session(session)
    assert_success(result, "stale-token reactive renewal")
  ensure
    stop_renewable_session(session)
  end

  def test_force_refresh_replaces_a_fresh_generation_once
    session = start_renewable_session
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    credential_dir = File.dirname(helper)
    posts_before = @harness.token_attempts

    assert_helper_token(
      @harness.run_generated_helper(helper, "--force-refresh"),
      LauncherHarness::RENEWED_INSTALLATION_TOKEN
    )
    assert_equal posts_before + 1, @harness.token_attempts
    assert_equal "2", parse_state_file(File.join(credential_dir, "current-token.meta")).fetch("generation")
    assert_equal "success", parse_state_file(File.join(credential_dir, "renewal-result")).fetch("outcome")

    result = finish_renewable_session(session)
    assert_success(result, "forced reactive renewal")
  ensure
    stop_renewable_session(session)
  end

  def test_force_request_before_first_cadence_wait_is_serviced_immediately
    @harness.enable_renewal_gate("before-first-wait")
    session = start_renewable_session(wait_for_first_wait: false)
    wait_until { @harness.renewal_gate_started?("before-first-wait") }
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    credential_dir = File.dirname(helper)
    helper_marker = File.join(@harness.renewal_control_dir, "pre-wait-force-helper-waiting")

    request = Thread.new do
      @harness.run_generated_helper(helper, "--force-refresh", env: {"FAKE_HELPER_WAIT_MARKER" => helper_marker})
    end
    wait_until { File.exist?(helper_marker) }
    assert_equal 1, @harness.token_attempts
    refute @harness.renewal_wait_started?(1)

    @harness.release_renewal_gate("before-first-wait")
    assert_helper_token(request.value, LauncherHarness::RENEWED_INSTALLATION_TOKEN)
    wait_until { @harness.renewal_wait_started?(1) }
    assert_equal 2, @harness.token_attempts
    assert_equal "2", parse_state_file(File.join(credential_dir, "current-token.meta")).fetch("generation")
    assert_operator @harness.events.index { |event| event.start_with?("curl:token attempt=2 ") }, :<,
      @harness.events.index { |event| event == "renewal:wait seconds=2700 ordinal=1" }

    result = finish_renewable_session(session)
    assert_success(result, "force request before first cadence wait")
  ensure
    @harness&.release_renewal_gate("before-first-wait")
    request&.join
    stop_renewable_session(session)
  end

  def test_force_request_after_attempt_completion_precedes_the_next_cadence_wait
    third_token = "synthetic-third-installation-token"
    sequence = [
      @harness.token_response(LauncherHarness::INSTALLATION_TOKEN),
      @harness.token_response(LauncherHarness::RENEWED_INSTALLATION_TOKEN),
      @harness.token_response(third_token)
    ]
    @harness.enable_renewal_gate("after-attempt")
    session = start_renewable_session(sequence: sequence)
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    metadata_file = File.join(File.dirname(helper), "current-token.meta")
    @harness.advance_clock(2700)

    assert_helper_token(@harness.run_generated_helper(helper), LauncherHarness::RENEWED_INSTALLATION_TOKEN)
    wait_until { @harness.renewal_gate_started?("after-attempt") }
    helper_marker = File.join(@harness.renewal_control_dir, "post-attempt-force-helper-waiting")
    request = Thread.new do
      @harness.run_generated_helper(helper, "--force-refresh", env: {"FAKE_HELPER_WAIT_MARKER" => helper_marker})
    end
    wait_until { File.exist?(helper_marker) }
    refute @harness.renewal_wait_started?(2)

    @harness.release_renewal_gate("after-attempt")
    assert_helper_token(request.value, third_token)
    wait_until { @harness.renewal_wait_started?(2) }
    assert_equal 3, @harness.token_attempts
    assert_equal "3", parse_state_file(metadata_file).fetch("generation")
    assert_operator @harness.events.index { |event| event.start_with?("curl:token attempt=3 ") }, :<,
      @harness.events.index { |event| event == "renewal:wait seconds=2700 ordinal=2" }

    result = finish_renewable_session(session)
    assert_success(result, "force request between attempt and next cadence wait")
  ensure
    @harness&.release_renewal_gate("after-attempt")
    request&.join
    stop_renewable_session(session)
  end

  def test_force_request_after_token_publication_remains_pending_for_one_later_serial_attempt
    third_token = "synthetic-third-installation-token"
    sequence = [
      @harness.token_response(LauncherHarness::INSTALLATION_TOKEN),
      @harness.token_response(LauncherHarness::RENEWED_INSTALLATION_TOKEN),
      @harness.token_response(third_token)
    ]
    @harness.enable_renewal_gate("after-publication")
    session = start_renewable_session(sequence: sequence)
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    credential_dir = File.dirname(helper)
    metadata_file = File.join(credential_dir, "current-token.meta")
    result_file = File.join(credential_dir, "renewal-result")

    @harness.release_renewal_wait(1)
    wait_until { @harness.renewal_gate_started?("after-publication") }
    assert_equal "2", parse_state_file(metadata_file).fetch("generation")
    assert_equal "0", parse_state_file(result_file).fetch("attempt")

    helper_marker = File.join(@harness.renewal_control_dir, "publication-boundary-force-helper-waiting")
    request = Thread.new do
      @harness.run_generated_helper(helper, "--force-refresh", env: {"FAKE_HELPER_WAIT_MARKER" => helper_marker})
    end
    wait_until { File.exist?(helper_marker) }
    assert_equal 2, @harness.token_attempts

    @harness.release_renewal_gate("after-publication")
    assert_helper_token(request.value, third_token)
    wait_until { @harness.renewal_wait_started?(2) }
    assert_equal 3, @harness.token_attempts
    assert_equal "3", parse_state_file(metadata_file).fetch("generation")
    assert_equal({"attempt" => "2", "outcome" => "success", "generation" => "3"},
      parse_state_file(result_file).slice("attempt", "outcome", "generation"))
    attempt_two_complete = @harness.events.index { |event| event == "curl:token-complete attempt=2" }
    attempt_three_start = @harness.events.index { |event| event.start_with?("curl:token attempt=3 ") }
    refute_nil attempt_two_complete
    refute_nil attempt_three_start
    assert_operator attempt_two_complete, :<, attempt_three_start,
      "installation-token POSTs overlapped instead of remaining serial"
    assert_equal 1, @harness.events.grep(/^curl:token attempt=2 /).length
    assert_equal 1, @harness.events.grep(/^curl:token attempt=3 /).length

    result = finish_renewable_session(session)
    assert_success(result, "force request across token/result publication boundary")
  ensure
    @harness&.release_renewal_gate("after-publication")
    request&.join
    stop_renewable_session(session)
  end

  def test_concurrent_stale_helpers_and_force_during_in_progress_renewal_share_one_attempt
    sequence = [
      @harness.token_response(LauncherHarness::INSTALLATION_TOKEN),
      @harness.blocked_token_response(LauncherHarness::RENEWED_INSTALLATION_TOKEN)
    ]
    session = start_renewable_session(sequence: sequence)
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    credential_dir = File.dirname(helper)
    metadata_file = File.join(credential_dir, "current-token.meta")
    @harness.advance_clock(2700)

    requests = 3.times.map { Thread.new { @harness.run_generated_helper(helper) } }
    wait_until { @harness.token_attempt_started?(2) }
    force_marker = File.join(@harness.renewal_control_dir, "force-helper-waiting")
    force = Thread.new do
      @harness.run_generated_helper(helper, "--force-refresh", env: {"FAKE_HELPER_WAIT_MARKER" => force_marker})
    end
    wait_until { File.exist?(force_marker) }
    assert_equal 2, @harness.token_attempts
    @harness.release_token_attempt(2)
    results = requests.map(&:value) << force.value

    results.each { |result| assert_helper_token(result, LauncherHarness::RENEWED_INSTALLATION_TOKEN) }
    assert_equal 2, @harness.token_attempts
    assert_equal "2", parse_state_file(metadata_file).fetch("generation")
    assert_equal 1, @harness.events.grep(/^curl:token attempt=2 /).length

    result = finish_renewable_session(session)
    assert_success(result, "coalesced reactive renewal")
  ensure
    @harness.release_token_attempt(2) if @harness&.token_attempt_started?(2)
    requests&.each(&:join)
    force&.join
    stop_renewable_session(session)
  end

  def test_failed_reactive_renewal_preserves_state_and_a_new_request_interrupts_retry_wait
    sequence = [
      @harness.token_response(LauncherHarness::INSTALLATION_TOKEN),
      @harness.renewal_failure,
      @harness.token_response(LauncherHarness::RENEWED_INSTALLATION_TOKEN)
    ]
    session = start_renewable_session(sequence: sequence)
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    credential_dir = File.dirname(helper)
    token_file = File.join(credential_dir, "current-token")
    metadata_file = File.join(credential_dir, "current-token.meta")
    result_file = File.join(credential_dir, "renewal-result")
    @harness.advance_clock(2700)

    failed = @harness.run_generated_helper(helper)
    refute failed.status.success?
    assert_empty failed.stdout
    assert_includes failed.stderr, "GitHub credential renewal failed"
    assert_equal LauncherHarness::INSTALLATION_TOKEN, File.binread(token_file)
    assert_equal "1", parse_state_file(metadata_file).fetch("generation")
    assert_equal({"attempt" => "1", "outcome" => "failure", "generation" => "1"},
      parse_state_file(result_file).slice("attempt", "outcome", "generation"))
    wait_until { @harness.renewal_wait_started?(2) }
    assert_equal "300", File.read(File.join(@harness.renewal_control_dir, "wait-2.started"))

    assert_helper_token(@harness.run_generated_helper(helper), LauncherHarness::RENEWED_INSTALLATION_TOKEN)
    assert_equal 3, @harness.token_attempts
    wait_until { @harness.renewal_wait_started?(3) }
    assert_equal "2700", File.read(File.join(@harness.renewal_control_dir, "wait-3.started"))

    result = finish_renewable_session(session)
    assert_success(result, "reactive failure and interruption recovery")
  ensure
    stop_renewable_session(session)
  end

  def test_metadata_publication_failure_rolls_back_token_and_preserves_generation
    session = start_renewable_session
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    credential_dir = File.dirname(helper)
    token_file = File.join(credential_dir, "current-token")
    metadata_file = File.join(credential_dir, "current-token.meta")
    original_metadata = File.binread(metadata_file)
    @harness.advance_clock(2700)
    @harness.fail_next_metadata_publication

    failed = @harness.run_generated_helper(helper)
    refute failed.status.success?
    assert_empty failed.stdout
    assert_equal LauncherHarness::INSTALLATION_TOKEN, File.binread(token_file)
    assert_equal original_metadata, File.binread(metadata_file)
    assert_equal "failure", parse_state_file(File.join(credential_dir, "renewal-result")).fetch("outcome")
    assert_empty Dir[File.join(credential_dir, "current-token.previous.*")]

    result = finish_renewable_session(session)
    assert_success(result, "metadata publication rollback")
  ensure
    stop_renewable_session(session)
  end

  def test_proactive_boundary_and_reactive_request_race_publish_one_generation
    sequence = [
      @harness.token_response(LauncherHarness::INSTALLATION_TOKEN),
      @harness.blocked_token_response(LauncherHarness::RENEWED_INSTALLATION_TOKEN)
    ]
    session = start_renewable_session(sequence: sequence)
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    metadata_file = File.join(File.dirname(helper), "current-token.meta")
    @harness.advance_clock(2700)

    request = Thread.new { @harness.run_generated_helper(helper) }
    @harness.release_renewal_wait(1)
    wait_until { @harness.token_attempt_started?(2) }
    assert_equal 2, @harness.token_attempts
    @harness.release_token_attempt(2)
    assert_helper_token(request.value, LauncherHarness::RENEWED_INSTALLATION_TOKEN)
    assert_equal 2, @harness.token_attempts
    assert_equal "2", parse_state_file(metadata_file).fetch("generation")

    result = finish_renewable_session(session)
    assert_success(result, "proactive and reactive race")
  ensure
    @harness.release_token_attempt(2) if @harness&.token_attempt_started?(2)
    request&.join
    stop_renewable_session(session)
  end

  def test_missing_malformed_and_future_metadata_each_require_reactive_renewal
    tokens = %w[renewed-two renewed-three renewed-four renewed-five]
    sequence = [@harness.token_response(LauncherHarness::INSTALLATION_TOKEN)] +
      tokens.map { |token| @harness.token_response(token) }
    session = start_renewable_session(sequence: sequence)
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    metadata_file = File.join(File.dirname(helper), "current-token.meta")
    invalid_states = [
      nil,
      "generation=bad\npublished_at_epoch=#{@harness.synthetic_epoch}\n",
      "generation=2\npublished_at_epoch=bad\n",
      "generation=3\npublished_at_epoch=#{@harness.synthetic_epoch + 60}\n"
    ]

    invalid_states.zip(tokens).each_with_index do |(contents, expected_token), index|
      contents ? File.write(metadata_file, contents) : FileUtils.rm_f(metadata_file)
      assert_helper_token(@harness.run_generated_helper(helper), expected_token)
      assert_equal index + 2, @harness.token_attempts
    end

    result = finish_renewable_session(session)
    assert_success(result, "invalid freshness metadata recovery")
  ensure
    stop_renewable_session(session)
  end

  def test_invalid_freshness_metadata_is_not_accepted_and_helper_wait_is_bounded
    session = start_renewable_session
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    credential_dir = File.dirname(helper)
    metadata_file = File.join(credential_dir, "current-token.meta")
    pid_file = File.join(credential_dir, "renewal-worker.pid")

    File.write(metadata_file, "generation=bad\npublished_at_epoch=#{@harness.synthetic_epoch}\n")
    assert_helper_token(@harness.run_generated_helper(helper), LauncherHarness::RENEWED_INSTALLATION_TOKEN)

    dummy_pid = Process.spawn("/bin/bash", "-c", 'trap "" USR1 USR2; while :; do /bin/sleep 1; done')
    File.write(pid_file, "#{dummy_pid}\n")
    @harness.advance_clock(2700)
    initial_clock = @harness.synthetic_epoch
    File.write(@harness.helper_clock_file, initial_clock.to_s)
    timed_out = @harness.run_generated_helper(
      helper,
      env: {"FAKE_HELPER_CLOCK" => @harness.helper_clock_file}
    )
    refute timed_out.status.success?
    assert_empty timed_out.stdout
    assert_includes timed_out.stderr, "GitHub credential refresh timed out"
    assert_operator Integer(File.read(@harness.helper_clock_file), 10), :>=, initial_clock + 40
    assert_equal 2, @harness.token_attempts

    result = finish_renewable_session(session)
    assert_success(result, "invalid metadata and bounded helper wait")
  ensure
    if dummy_pid
      begin
        Process.kill("TERM", dummy_pid)
      rescue
        nil
      end
      begin
        Process.wait(dummy_pid)
      rescue
        nil
      end
    end
    stop_renewable_session(session)
  end

  def test_ensure_fresh_no_op_preserves_remaining_proactive_cadence
    session = start_renewable_session
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    credential_dir = File.dirname(helper)
    metadata_file = File.join(credential_dir, "current-token.meta")
    worker_pid = Integer(File.read(File.join(credential_dir, "renewal-worker.pid")), 10)
    @harness.advance_clock(600)

    Process.kill("USR1", worker_pid)
    wait_until { @harness.renewal_wait_started?(2) }
    remaining = Integer(File.read(File.join(@harness.renewal_control_dir, "wait-2.started")), 10)
    assert_operator remaining, :<=, 2100
    assert_operator remaining, :>=, 2098
    assert_equal 1, @harness.token_attempts
    assert_equal "1", parse_state_file(metadata_file).fetch("generation")

    result = finish_renewable_session(session)
    assert_success(result, "ensure-fresh no-op cadence")
  ensure
    stop_renewable_session(session)
  end

  def test_worker_readiness_failure_prevents_codex_start
    result = @harness.run(env: @harness.renewable_app_env.merge("FAKE_FAIL_READY_CHMOD" => "1"))

    refute result.status.success?
    assert_includes result.stderr, "renewal worker exited before becoming ready"
    assert_empty @harness.codex_invocations
    assert_empty @harness.launcher_temporary_paths
  end

  def test_shutdown_before_first_cadence_wait_does_not_create_or_retain_a_wait
    @harness.enable_renewal_gate("before-first-wait")
    session = start_renewable_session(wait_for_first_wait: false)
    credential_dir = session.fetch(:credential_dir)
    wait_until { @harness.renewal_gate_started?("before-first-wait") }
    launcher_pid = session.fetch(:wait_thread).pid
    codex_pid = @harness.fake_codex_pid
    worker_pid = @harness.renewal_worker_pid(credential_dir)
    gate_pid = @harness.renewal_gate_pid("before-first-wait")

    @harness.release_codex
    wait_until { File.exist?(File.join(credential_dir, ".shutting-down")) }
    assert @harness.process_alive?(worker_pid)
    refute @harness.renewal_wait_started?(1)

    @harness.release_renewal_gate("before-first-wait")
    result = complete_renewable_session(session)
    assert_success(result, "shutdown before first cadence wait")
    refute @harness.renewal_wait_started?(1)
    [launcher_pid, codex_pid, worker_pid, gate_pid].each do |pid|
      refute @harness.process_alive?(pid), "launcher-owned process #{pid} survived teardown"
    end
    refute File.exist?(credential_dir)
    assert_empty @harness.launcher_temporary_paths
  ensure
    @harness&.release_renewal_gate("before-first-wait")
    stop_renewable_session(session)
  end

  def test_shutdown_before_later_cadence_wait_does_not_create_or_retain_a_wait
    @harness.enable_renewal_gate("before-wait", 2)
    session = start_renewable_session
    credential_dir = session.fetch(:credential_dir)
    @harness.release_renewal_wait(1)
    wait_until { @harness.renewal_gate_started?("before-wait", 2) }
    assert_equal 2, @harness.token_attempts
    refute @harness.renewal_wait_started?(2)
    worker_pid = @harness.renewal_worker_pid(credential_dir)
    gate_pid = @harness.renewal_gate_pid("before-wait", 2)

    @harness.release_codex
    wait_until { File.exist?(File.join(credential_dir, ".shutting-down")) }
    assert @harness.process_alive?(worker_pid)
    refute @harness.renewal_wait_started?(2)

    @harness.release_renewal_gate("before-wait", 2)
    result = complete_renewable_session(session)
    assert_success(result, "shutdown before later cadence wait")
    refute @harness.renewal_wait_started?(2)
    refute @harness.process_alive?(worker_pid)
    refute @harness.process_alive?(gate_pid)
    refute File.exist?(credential_dir)
    assert_empty @harness.launcher_temporary_paths
  ensure
    @harness&.release_renewal_gate("before-wait", 2)
    stop_renewable_session(session)
  end

  def test_shutdown_during_reactive_renewal_fails_waiting_helper_and_prevents_publication
    sequence = [
      @harness.token_response(LauncherHarness::INSTALLATION_TOKEN),
      @harness.blocked_token_response(LauncherHarness::RENEWED_INSTALLATION_TOKEN)
    ]
    session = start_renewable_session(sequence: sequence)
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    credential_dir = File.dirname(helper)
    @harness.advance_clock(2700)
    request = Thread.new { @harness.run_generated_helper(helper) }
    wait_until { @harness.token_attempt_started?(2) }
    renewal_pid = @harness.renewal_attempt_pid(1)
    request_pid = @harness.token_request_pid(2)

    Process.kill("TERM", session.fetch(:wait_thread).pid)
    wait_until { File.exist?(File.join(credential_dir, ".shutting-down")) }
    helper_result = request.value
    refute helper_result.status.success?
    assert_empty helper_result.stdout
    assert_match(/GitHub credential session is shutting down|Cannot verify or access the GitHub credential renewal worker/, helper_result.stderr)

    result = complete_renewable_session(session)
    assert_equal 143, result.status.exitstatus, failure_message("shutdown during blocked renewal", result)
    assert_equal 1, @harness.events.count("state:current-token-published")
    assert_equal 1, @harness.events.count("state:current-token-meta-published")
    assert_equal 1, @harness.events.count("state:renewal-result-published")
    refute @harness.process_alive?(renewal_pid), "renewal boundary survived launcher cleanup"
    refute @harness.process_alive?(request_pid), "blocked token request survived launcher cleanup"
    refute File.exist?(credential_dir)
    assert_empty @harness.launcher_temporary_paths
  ensure
    @harness&.release_token_attempt(2) if @harness&.token_attempt_started?(2)
    stop_renewable_session(session)
    request&.join
    begin
      Process.kill("KILL", -renewal_pid) if renewal_pid
    rescue Errno::ESRCH
      nil
    end
    begin
      Process.kill("KILL", request_pid) if request_pid && @harness&.process_alive?(request_pid)
    rescue Errno::ESRCH
      nil
    end
  end

  def test_shutdown_at_post_publication_boundary_reaps_attempt_without_result_publication
    @harness.enable_renewal_gate("after-publication")
    session = start_renewable_session
    credential_dir = session.fetch(:credential_dir)
    result_file = File.join(credential_dir, "renewal-result")
    @harness.release_renewal_wait(1)
    wait_until { @harness.renewal_gate_started?("after-publication") }
    assert_equal "0", parse_state_file(result_file).fetch("attempt")
    assert_equal 1, @harness.events.count("state:renewal-result-published")
    renewal_pid = @harness.renewal_attempt_pid(1)
    gate_pid = @harness.renewal_gate_pid("after-publication")

    Process.kill("TERM", session.fetch(:wait_thread).pid)
    wait_until { File.exist?(File.join(credential_dir, ".shutting-down")) }
    result = complete_renewable_session(session)
    assert_equal 143, result.status.exitstatus, failure_message("shutdown after publication", result)
    assert_equal 1, @harness.events.count("state:renewal-result-published")
    refute @harness.process_alive?(renewal_pid), "renewal boundary survived launcher cleanup"
    refute @harness.process_alive?(gate_pid), "post-publication gate survived launcher cleanup"
    refute File.exist?(credential_dir)
    assert_empty @harness.launcher_temporary_paths
  ensure
    begin
      Process.kill("KILL", -renewal_pid) if renewal_pid
    rescue Errno::ESRCH
      nil
    end
    begin
      Process.kill("KILL", gate_pid) if gate_pid && @harness&.process_alive?(gate_pid)
    rescue Errno::ESRCH
      nil
    end
    stop_renewable_session(session)
  end

  def test_successful_renewal_updates_helper_and_askpass_atomically_without_restarting_codex
    session = start_renewable_session
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    askpass = env_fact("GIT_ASKPASS", "value")
    credential_dir = File.dirname(helper)
    codex_pid = File.read(@harness.started_marker)
    assert_helper_token(@harness.run_generated_helper(helper), LauncherHarness::INSTALLATION_TOKEN)
    %w[
      AGENT_LAUNCHER_TEST_MODE FAKE_RENEWAL_CONTROL_DIR
      FAKE_TOKEN_SEQUENCE_JSON FAKE_TOKEN_ATTEMPT_FILE FAKE_LAUNCHER_CLOCK
    ].each do |name|
      assert_equal "unset", source_fact(name, "state"), name
    end

    readings = []
    keep_reading = true
    reader = Thread.new do
      while keep_reading
        reading = @harness.run_generated_helper(helper)
        readings << [reading.status.success?, reading.stdout]
      end
    end

    @harness.release_renewal_wait(1)
    wait_until { @harness.token_attempts >= 2 && @harness.renewal_wait_started?(2) }
    keep_reading = false
    reader.join

    assert_equal codex_pid, File.read(@harness.started_marker)
    assert_equal 1, @harness.codex_invocations.length
    assert secret_fact("GH_TOKEN", "matches_installation_token")
    assert_helper_token(@harness.run_generated_helper(helper), LauncherHarness::RENEWED_INSTALLATION_TOKEN)
    assert_helper_token(
      @harness.run_generated_helper(askpass, "Password for 'https://github.com':"),
      LauncherHarness::RENEWED_INSTALLATION_TOKEN
    )
    assert readings.any?, "atomic reader did not observe the credential file"
    allowed = [LauncherHarness::INSTALLATION_TOKEN, LauncherHarness::RENEWED_INSTALLATION_TOKEN].map { |token| "#{token}\n" }
    assert readings.all? { |success, output| success && allowed.include?(output) },
      "atomic reader observed unavailable or partial credential state"
    assert_empty Dir[File.join(credential_dir, "current-token.tmp.*")]
    assert_equal "2700", File.read(File.join(@harness.renewal_control_dir, "wait-2.started"))
    assert_operator @harness.events.count { |event| event == "openssl:sign source_credentials_present=true" }, :>=, 2

    wait_pid = @harness.renewal_wait_pid(2)
    result = finish_renewable_session(session)
    assert_success(result, "successful renewable App session")
    diagnostic_material = [result.stdout, result.stderr, @harness.events.join("\n"), File.read(@harness.codex_log)].join("\n")
    refute_includes diagnostic_material, LauncherHarness::INSTALLATION_TOKEN
    refute_includes diagnostic_material, LauncherHarness::RENEWED_INSTALLATION_TOKEN
    refute_includes diagnostic_material, LauncherHarness::PRIVATE_KEY_CONTENT.strip
    refute_includes diagnostic_material, @harness.key_file
    refute process_alive?(wait_pid), "renewal wait process survived launcher cleanup"
    assert_empty @harness.launcher_temporary_paths
  ensure
    keep_reading = false
    reader&.join
    stop_renewable_session(session)
  end

  def test_failed_renewal_retains_token_retries_after_five_minutes_and_recovers
    sequence = [
      @harness.token_response(LauncherHarness::INSTALLATION_TOKEN),
      @harness.renewal_timeout,
      @harness.token_response(LauncherHarness::RENEWED_INSTALLATION_TOKEN)
    ]
    session = start_renewable_session(sequence: sequence)
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    initial_mint = @harness.events.find { |event| event.start_with?("curl:token attempt=1 ") }
    refute_includes initial_mint, "connect_timeout="
    refute_includes initial_mint, "max_time="

    @harness.release_renewal_wait(1)
    wait_until { @harness.token_attempts >= 2 && @harness.renewal_wait_started?(2) }
    assert_equal "300", File.read(File.join(@harness.renewal_control_dir, "wait-2.started"))
    assert_helper_token(@harness.run_generated_helper(helper), LauncherHarness::INSTALLATION_TOKEN)
    timed_out_renewal = @harness.events.find { |event| event.start_with?("curl:token attempt=2 ") }
    assert_includes timed_out_renewal, "outcome=timeout"
    assert_includes timed_out_renewal, "connect_timeout=10"
    assert_includes timed_out_renewal, "max_time=30"
    assert_equal 1, @harness.codex_invocations.length

    @harness.release_renewal_wait(2)
    wait_until { @harness.token_attempts >= 3 && @harness.renewal_wait_started?(3) }
    assert_helper_token(@harness.run_generated_helper(helper), LauncherHarness::RENEWED_INSTALLATION_TOKEN)
    assert_equal "2700", File.read(File.join(@harness.renewal_control_dir, "wait-3.started"))
    assert_equal 1, @harness.codex_invocations.length
    recovered_renewal = @harness.events.find { |event| event.start_with?("curl:token attempt=3 ") }
    assert_includes recovered_renewal, "connect_timeout=10"
    assert_includes recovered_renewal, "max_time=30"

    wait_pid = @harness.renewal_wait_pid(3)
    result = finish_renewable_session(session)
    assert_success(result, "renewal failure and recovery")
    assert_equal 1, result.stderr.scan("GitHub credential renewal failed").length
    warning_material = result.stderr
    refute_includes warning_material, LauncherHarness::INSTALLATION_TOKEN
    refute_includes warning_material, LauncherHarness::RENEWED_INSTALLATION_TOKEN
    refute_includes warning_material, LauncherHarness::PRIVATE_KEY_CONTENT.strip
    refute_includes warning_material, @harness.key_file
    refute process_alive?(wait_pid), "renewal wait process survived timeout recovery cleanup"
    assert_empty @harness.launcher_temporary_paths
  ensure
    stop_renewable_session(session)
  end

  def test_current_token_helper_fails_safely_when_authoritative_state_is_unavailable
    session = start_renewable_session
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    credential_dir = File.dirname(helper)
    token_file = File.join(credential_dir, "current-token")
    FileUtils.rm_f(File.join(credential_dir, "renewal-worker.ready"))
    File.truncate(token_file, 0)

    unavailable = @harness.run_generated_helper(helper)
    refute unavailable.status.success?
    assert_empty unavailable.stdout
    assert_includes unavailable.stderr, "Cannot verify or access the GitHub credential renewal worker from this execution context"
    refute_includes unavailable.stderr, LauncherHarness::PRIVATE_KEY_CONTENT.strip
    refute_includes unavailable.stderr, @harness.key_file
    FileUtils.rm_f(token_file)
    missing = @harness.run_generated_helper(helper)
    refute missing.status.success?
    assert_empty missing.stdout

    result = finish_renewable_session(session)
    assert_success(result, "unavailable helper state")
    assert_empty @harness.launcher_temporary_paths
  ensure
    stop_renewable_session(session)
  end

  def test_app_resume_session_renews_without_prompt_or_restart
    session = start_renewable_session("--resume", "renewable-session")
    helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    codex_pid = File.read(@harness.started_marker)

    @harness.release_renewal_wait(1)
    wait_until { @harness.token_attempts >= 2 && @harness.renewal_wait_started?(2) }
    assert_helper_token(@harness.run_generated_helper(helper), LauncherHarness::RENEWED_INSTALLATION_TOKEN)
    assert_equal codex_pid, File.read(@harness.started_marker)
    assert_equal @harness.expected_codex_args("resume", "renewable-session"), @harness.invocation.fetch("args")
    assert_equal "unset", env_fact("AGENT_PROMPT_FILE", "state")

    result = finish_renewable_session(session)
    assert_success(result, "renewable resume")
    assert_empty @harness.launcher_temporary_paths
  ensure
    stop_renewable_session(session)
  end

  def test_disabled_mode_creates_no_renewal_infrastructure_even_with_test_hooks_present
    result = @harness.run(env: {
      "AGENT_LAUNCHER_TEST_MODE" => "1",
      "FAKE_RENEWAL_CONTROL_DIR" => @harness.renewal_control_dir,
      "FAKE_TOKEN_SEQUENCE_JSON" => @harness.token_sequence_json,
      "FAKE_TOKEN_ATTEMPT_FILE" => @harness.token_attempt_file
    })

    assert_success(result, "disabled renewal hooks")
    assert_equal "unset", env_fact("AGENT_GITHUB_TOKEN_HELPER", "state")
    %w[
      AGENT_LAUNCHER_TEST_MODE FAKE_RENEWAL_CONTROL_DIR
      FAKE_TOKEN_SEQUENCE_JSON FAKE_TOKEN_ATTEMPT_FILE
    ].each do |name|
      assert_equal "unset", source_fact(name, "state"), name
    end
    assert_equal 0, @harness.token_attempts
    refute @harness.renewal_wait_started?(1)
    assert_empty @harness.events.grep(/^curl:/)
    assert_empty @harness.launcher_temporary_paths
  end

  def test_local_validation_failures_precede_app_security_operations
    @harness.write_repository_file("dirty.txt", "dirty\n")
    dirty = @harness.run(env: @harness.app_env)
    refute dirty.status.success?
    assert_empty @harness.events

    @harness = replace_harness
    @harness.set_origin("https://github.com/other/#{LauncherHarness::REPOSITORY}")
    origin = @harness.run(env: @harness.app_env)
    refute origin.status.success?
    assert_empty @harness.events

    @harness = replace_harness
    invalid = @harness.run("--resume", "abc", "--issue", "7", env: @harness.app_env)
    refute invalid.status.success?
    assert_empty @harness.events
  end

  def test_git_metadata_and_provenance_for_developer_author
    result = @harness.run("--issue", "7", "--skip-issue-fetch", "--extra-prompt-file", prepare_extra)
    assert_success(result, "developer metadata")
    expected = {
      "GIT_AUTHOR_NAME" => "Test Developer",
      "GIT_COMMITTER_NAME" => "Test Developer",
      "GIT_AUTHOR_EMAIL" => "developer@example.test",
      "GIT_COMMITTER_EMAIL" => "developer@example.test",
      "AGENT_NAME" => "test-agent",
      "AGENT_GIT_MODE" => "developer-author",
      "AGENT_LAUNCHED_BY_NAME" => "Test Developer",
      "AGENT_LAUNCHED_BY_EMAIL" => "developer@example.test",
      "AGENT_REPO_ROOT" => @harness.repository,
      "AGENT_GITHUB_ACCESS_MODE" => "disabled",
      "AGENT_PROMPT_FILE" => "docs/AGENT_PROMPT.txt",
      "AGENT_ISSUE_NUMBER" => "7",
      "AGENT_EXTRA_PROMPT_FILE" => "docs/EXTRA_PROMPT.txt"
    }
    expected.each { |name, value| assert_equal value, env_fact(name, "value"), name }
  end

  def test_agent_author_uses_deterministic_local_identity
    result = @harness.run(env: {"AGENT_GIT_MODE" => "agent-author", "AGENT_NAME" => "review-agent"})
    assert_success(result, "agent author")
    assert_equal "review-agent", env_fact("GIT_AUTHOR_NAME", "value")
    assert_equal "review-agent@noreply.local", env_fact("GIT_AUTHOR_EMAIL", "value")
    assert_equal "review-agent", env_fact("GIT_COMMITTER_NAME", "value")
    assert_equal "review-agent@noreply.local", env_fact("GIT_COMMITTER_EMAIL", "value")
  end

  def test_absent_developer_identity_does_not_fail_or_modify_global_git_config
    synthetic_global = File.join(@harness.home, ".gitconfig")
    File.write(synthetic_global, "[alias]\n  synthetic = status\n")
    before = File.binread(synthetic_global)
    Open3.capture3(
      {"HOME" => @harness.home, "GIT_CONFIG_NOSYSTEM" => "1", "PATH" => "/usr/bin:/bin"},
      "git", "config", "--local", "--unset-all", "user.name",
      chdir: @harness.repository,
      unsetenv_others: true
    )
    Open3.capture3(
      {"HOME" => @harness.home, "GIT_CONFIG_NOSYSTEM" => "1", "PATH" => "/usr/bin:/bin"},
      "git", "config", "--local", "--unset-all", "user.email",
      chdir: @harness.repository,
      unsetenv_others: true
    )

    result = @harness.run(env: {"DEVELOPER_NAME" => "", "DEVELOPER_EMAIL" => ""})
    assert_success(result, "absent identity")
    assert_equal "unset", env_fact("GIT_AUTHOR_NAME", "state")
    assert_equal "unset", env_fact("GIT_AUTHOR_EMAIL", "state")
    assert_equal before, File.binread(synthetic_global)
  end

  def test_codex_exit_status_is_preserved_and_cleanup_runs_for_normal_and_resume
    @harness.write_host_env_hook("PATH=\"$PATH\"\nexport PATH\n")
    @harness.commit_all("Add cleanup host hook")
    failed = @harness.run(env: {"FAKE_CODEX_EXIT" => "17"})
    assert_equal 17, failed.status.exitstatus, failure_message("normal failure", failed)
    assert_equal 1, @harness.codex_invocations.length
    assert_empty @harness.launcher_temporary_paths

    @harness = replace_harness
    resumed = @harness.run("--resume", "abc", env: {"FAKE_CODEX_EXIT" => "23"})
    assert_equal 23, resumed.status.exitstatus, failure_message("resume failure", resumed)
    assert_equal 1, @harness.codex_invocations.length
    assert_empty @harness.launcher_temporary_paths
  end

  def test_app_temporary_config_and_askpass_are_cleaned_after_success_and_failure
    success = @harness.run_app
    assert_success(success, "app success cleanup")
    assert_equal "set", env_fact("GH_CONFIG_DIR", "state")
    assert_equal "set", env_fact("GIT_ASKPASS", "state")
    assert_empty @harness.launcher_temporary_paths

    @harness = replace_harness
    session = start_renewable_session(env: {"FAKE_CODEX_EXIT" => "19"})
    wait_pid = @harness.renewal_wait_pid(1)
    failure = finish_renewable_session(session)
    assert_equal 19, failure.status.exitstatus, failure_message("app failure cleanup", failure)
    refute process_alive?(wait_pid), "renewal wait process survived failed child cleanup"
    assert_empty @harness.launcher_temporary_paths
  ensure
    stop_renewable_session(session)
  end

  def test_sigint_is_forwarded_cleanup_runs_and_launcher_exits_130
    assert_signal_contract("INT", 130)
  end

  def test_sigterm_is_forwarded_cleanup_runs_and_launcher_exits_143
    assert_signal_contract("TERM", 143)
  end

  def test_debug_prompt_is_retained_private_exact_and_does_not_change_arguments
    result = @harness.run_app(env: {"DEBUG_CODEX_PROMPT" => "1"})
    assert_success(result, "debug prompt")
    paths = @harness.debug_prompt_paths
    assert_equal 1, paths.length
    path = paths.fetch(0)
    assert_includes result.stdout, "Debug prompt saved to: #{path}"
    assert_equal 0o600, File.stat(path).mode & 0o777
    assert_equal @harness.expected_prompt(mode: "app"), File.binread(path)
    assert_equal @harness.expected_codex_args(File.binread(path)), @harness.invocation.fetch("args")
    refute_includes File.binread(path), LauncherHarness::INSTALLATION_TOKEN
    refute_includes File.binread(path), LauncherHarness::PRIVATE_KEY_CONTENT.strip
    refute_includes File.binread(path), @harness.key_file
    assert_empty @harness.launcher_temporary_paths
  end

  def test_resume_debug_mode_creates_no_prompt_artifact
    result = @harness.run("--resume", "abc", env: {"DEBUG_CODEX_PROMPT" => "1"})
    assert_success(result, "resume debug")
    assert_empty @harness.debug_prompt_paths
    assert_equal @harness.expected_codex_args("resume", "abc"), @harness.invocation.fetch("args")
  end

  def test_codex_usage_collection_is_automatic_request_level_and_preserves_failed_child_status
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    host_path = trusted_usage_ruby_path
    payload = {
      "resourceLogs" => [{"scopeLogs" => [{"logRecords" => [
        codex_usage_record("thread-a", "gpt-a", 100, 20, 60, 10, 8),
        codex_usage_record("thread-b", "gpt-b", 40, 5, 5, 0, 2)
      ]}]}]
    }

    result = @harness.run(env: {
      "PATH" => host_path,
      "FAKE_CODEX_OTLP_JSON" => JSON.generate(payload),
      "FAKE_CODEX_EXIT" => "23"
    })

    assert_equal 23, result.status.exitstatus, failure_message("Codex usage collection", result)
    usage = @harness.usage_records.fetch(0)
    assert_equal "complete", usage.dig("collection", "state")
    assert_equal %w[thread-a thread-b], usage.fetch("provider_sessions")
    assert_equal %w[gpt-a gpt-b], usage.fetch("measurements").map { |measurement| measurement.fetch("model") }
    assert_equal 2, usage.dig("observed_totals", "measurement_count")
    assert_equal "unavailable", usage.dig("cost_summary", "state")
    assert_equal "source_does_not_report_cost", usage.dig("cost_summary", "reason")
    assert_equal 0o600, File.stat(File.join(@harness.telemetry_run_directories.fetch(0), "usage.json")).mode & 0o777
    assert_equal 23, @harness.telemetry_records.fetch(0).dig("termination", "child_exit_code")
    args = @harness.invocation.fetch("args")
    configs = args.each_index.filter_map { |index| args[index + 1] if args[index] == "-c" }
    assert configs.any? { |config| config.start_with?("otel.exporter=") }
    assert_includes configs, "otel.log_user_prompt=false"
  end

  def test_codex_usage_collector_receives_no_ambient_authority
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    collector_environment_log = File.join(@harness.root, "usage-collector-environment.jsonl")
    host_path = trusted_usage_ruby_path(environment_log: collector_environment_log)
    helper = @harness.write_repository_file("scripts/agent_run_outcomes.sh", <<~SH)
      #!/bin/sh
      printf '%s\n' "$*" >> "$FAKE_OUTCOME_LOG"
    SH
    File.chmod(0o755, helper)
    @harness.commit_all("Add synthetic outcome reconciler")
    outcome_log = File.join(@harness.root, "outcome.log")
    payload = {
      "resourceLogs" => [{"scopeLogs" => [{"logRecords" => [
        codex_usage_record("thread-minimal-env", "gpt-minimal-env", 12, 4, 2, 1, 1)
      ]}]}]
    }
    secret_environment = {
      "GITHUB_APP_ID" => LauncherHarness::APP_ID,
      "GITHUB_APP_INSTALLATION_ID" => LauncherHarness::INSTALLATION_ID,
      "GITHUB_APP_PRIVATE_KEY_PATH" => @harness.key_file,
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

    result = @harness.run_app(env: secret_environment.merge(
      "PATH" => host_path,
      "FAKE_EXPECTED_LAUNCHER_PATH" => host_path,
      "FAKE_CODEX_OTLP_JSON" => JSON.generate(payload),
      "FAKE_CODEX_EXIT" => "23",
      "FAKE_OUTCOME_LOG" => outcome_log
    ))

    assert_equal 23, result.status.exitstatus, failure_message("minimal Codex collector environment", result)
    usage = @harness.usage_records.fetch(0)
    assert_equal "complete", usage.dig("collection", "state")
    assert_equal "thread-minimal-env", usage.dig("measurements", 0, "provider_session_id")
    %w[HOME PATH LANG LC_ALL LC_CTYPE TMPDIR].each do |name|
      refute_includes collector_environment_names(collector_environment_log), name
    end
    secret_environment.each_key do |name|
      refute_includes collector_environment_names(collector_environment_log), name
    end
    secret_environment.each_value { |secret| refute_includes JSON.generate(usage), secret }

    assert secret_fact("GH_TOKEN", "matches_installation_token")
    assert secret_fact("GITHUB_TOKEN", "matches_installation_token")
    assert secret_fact("INSTALL_TOKEN", "matches_installation_token")
    assert_equal "set", env_fact("AGENT_GITHUB_TOKEN_HELPER", "state")
    assert_equal "set", env_fact("GIT_ASKPASS", "state")
    assert_equal "runtime_failed", @harness.telemetry_records.fetch(0).fetch("state")
    assert_equal ["--automatic", @harness.telemetry_run_directories.fetch(0).then { |directory| "--run #{File.basename(directory)}" }],
      File.readlines(outcome_log, chomp: true)
  end

  def test_sanitized_codex_collector_setup_failure_is_fail_open
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    host_path = trusted_usage_ruby_path(required_environment: "SYNTHETIC_USAGE_COLLECTOR_REQUIRED")
    helper = @harness.write_repository_file("scripts/agent_run_outcomes.sh", <<~SH)
      #!/bin/sh
      printf '%s\n' "$*" >> "$FAKE_OUTCOME_LOG"
    SH
    File.chmod(0o755, helper)
    @harness.commit_all("Add synthetic outcome reconciler")
    outcome_log = File.join(@harness.root, "outcome.log")

    result = @harness.run(env: {
      "PATH" => host_path,
      "SYNTHETIC_USAGE_COLLECTOR_REQUIRED" => "present-only-in-parent",
      "FAKE_CODEX_EXIT" => "17",
      "FAKE_OUTCOME_LOG" => outcome_log
    })

    assert_equal 17, result.status.exitstatus, failure_message("sanitized collector setup failure", result)
    usage = @harness.usage_records.fetch(0)
    assert_equal "unavailable", usage.dig("collection", "state")
    assert_equal "collector_setup_failed", usage.dig("collection", "reason")
    assert_equal "runtime_failed", @harness.telemetry_records.fetch(0).fetch("state")
    assert_equal 1, @harness.codex_invocations.length
    assert_equal 2, File.readlines(outcome_log, chomp: true).length
  end

  def test_codex_usage_observed_before_a_signalled_child_is_retained
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    payload = {
      "resourceLogs" => [{"scopeLogs" => [{"logRecords" => [
        codex_usage_record("thread-signal", "gpt-signal", 12, 4, 2, 0, 1)
      ]}]}]
    }
    stdin, stdout, stderr, wait_thread = @harness.spawn(
      env: {
        "PATH" => trusted_usage_ruby_path,
        "FAKE_CODEX_OTLP_JSON" => JSON.generate(payload),
        "FAKE_CODEX_WAIT" => "1"
      }
    )
    stdin.close
    wait_until { File.exist?(@harness.started_marker) }
    Process.kill("TERM", wait_thread.pid)
    status = Timeout.timeout(10) { wait_thread.value }
    captured_stdout = stdout.read
    captured_stderr = stderr.read
    stdout.close
    stderr.close

    result = LauncherHarness::Result.new(stdout: captured_stdout, stderr: captured_stderr, status: status)
    assert_equal 143, status.exitstatus, failure_message("signalled Codex usage", result)
    usage = @harness.usage_records.fetch(0)
    assert_equal "complete", usage.dig("collection", "state")
    assert_equal 1, usage.dig("observed_totals", "measurement_count")
    assert_equal "thread-signal", usage.dig("measurements", 0, "provider_session_id")
    assert_equal 143, @harness.telemetry_records.fetch(0).dig("termination", "child_exit_code")
  ensure
    if wait_thread&.alive?
      Process.kill("KILL", wait_thread.pid)
      wait_thread.value
    end
  end

  def test_codex_usage_opt_out_leaves_provider_otel_arguments_untouched_and_records_disabled
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    forwarded = '--config=otel.exporter="http://127.0.0.1:4318/v1/logs"'
    result = @harness.run(forwarded, env: {"AGENT_USAGE_TELEMETRY" => "0"})

    assert_success(result, "Codex usage opt-out")
    usage = @harness.usage_records.fetch(0)
    assert_equal "disabled", usage.dig("collection", "state")
    assert_includes @harness.invocation.fetch("args"), forwarded
  end

  def test_codex_usage_collector_unavailable_fails_open_and_keeps_run_telemetry
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    helper = @harness.write_repository_file("scripts/agent_run_outcomes.sh", <<~SH)
      #!/bin/sh
      printf '%s\n' "$*" >> "$FAKE_OUTCOME_LOG"
    SH
    File.chmod(0o755, helper)
    @harness.commit_all("Add synthetic outcome reconciler")
    outcome_log = File.join(@harness.root, "outcome.log")
    FileUtils.rm(File.join(@harness.repository, "scripts/agent_run_usage_collector.rb"))
    forwarded = 'otel.exporter="http://127.0.0.1:4318/v1/logs"'
    result = @harness.run("--allow-dirty", "-c", forwarded, env: {"FAKE_CODEX_EXIT" => "17", "FAKE_OUTCOME_LOG" => outcome_log})

    assert_equal 17, result.status.exitstatus
    assert_includes @harness.invocation.fetch("args"), forwarded
    assert_equal "unavailable", @harness.usage_records.fetch(0).dig("collection", "state")
    assert_equal "collector_unavailable", @harness.usage_records.fetch(0).dig("collection", "reason")
    assert_nil @harness.usage_records.fetch(0).dig("observed_totals", "input_total")
    assert_equal "runtime_failed", @harness.telemetry_records.fetch(0).fetch("state")
    outcome_invocations = File.readlines(outcome_log, chomp: true)
    assert_equal 2, outcome_invocations.length
    assert_equal "--automatic", outcome_invocations.fetch(0)
    assert_match(/\A--run run-/, outcome_invocations.fetch(1))
  end

  def test_codex_usage_survives_terminal_execution_telemetry_timestamp_failures
    [
      [3, "child finish timestamp"],
      [4, "run finish timestamp"]
    ].each do |failure_call, warning|
      @harness.close
      @harness = LauncherHarness.new(telemetry: true)
      @harness.override_telemetry_clock("timestamp", fail_on: failure_call)
      payload = {
        "resourceLogs" => [{"scopeLogs" => [{"logRecords" => [
          codex_usage_record("thread-retained", "gpt-retained", 3, 5, 1, 2, 2)
        ]}]}]
      }

      result = @harness.run("--allow-dirty", env: {
        "PATH" => trusted_usage_ruby_path,
        "FAKE_CODEX_OTLP_JSON" => JSON.generate(payload)
      })

      assert_success(result, warning)
      assert_includes result.stderr, "AGENT_TELEMETRY_WARNING: could not observe #{warning}"
      assert_equal "started", @harness.telemetry_records.fetch(0).fetch("state")
      usage = @harness.usage_records.fetch(0)
      assert_equal "complete", usage.dig("collection", "state")
      assert_equal 2, usage.dig("measurements", 0, "tokens", "input_uncached")
      validator = AgentRunUsage::Validator.new(usage)
      assert validator.validate, validator.errors.join("\n")
    end
  end

  def test_disabled_usage_fallback_uses_retained_run_start_when_terminal_clock_stays_unavailable
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    @harness.fail_telemetry_clock_from("timestamp", failure_call: 3)

    result = @harness.run("--allow-dirty", env: {"AGENT_USAGE_TELEMETRY" => "0"})

    assert_success(result, "persistent terminal timestamp failure")
    assert_includes result.stderr, "AGENT_TELEMETRY_WARNING: could not observe child finish timestamp"
    telemetry = @harness.telemetry_records.fetch(0)
    usage = @harness.usage_records.fetch(0)
    assert_equal "started", telemetry.fetch("state")
    assert_equal "disabled", usage.dig("collection", "state")
    assert_equal telemetry.dig("timing", "run_started_at"), usage.dig("collection", "finalized_at")
    validator = AgentRunUsage::Validator.new(usage)
    assert validator.validate, validator.errors.join("\n")
  end

  def test_outcome_reconciler_is_snapshotted_before_child_and_reused_after_terminal_finalization
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    helper = @harness.write_repository_file("scripts/agent_run_outcomes.sh", <<~SH)
      #!/bin/sh
      printf '%s|%s|%s|%s\n' "$*" "$OUTCOME_GH_BIN" "$OUTCOME_RUBY_BIN" "$OUTCOME_GIT_BIN" >> "$FAKE_OUTCOME_LOG"
      exit 0
    SH
    File.chmod(0o755, helper)
    @harness.commit_all("Add synthetic outcome reconciler")
    log = File.join(@harness.root, "outcome.log")
    child_tools = File.join(@harness.repository, "child-tools")
    FileUtils.mkdir_p(child_tools)
    host_tools = @harness.protected_host_directory("launcher-host-tools-")
    gh = File.join(host_tools, "gh")
    File.write(gh, "#!/bin/sh\nexit 0\n")
    File.chmod(0o700, gh)
    ruby = File.join(host_tools, "ruby")
    File.write(ruby, <<~RUBY)
      #!#{RbConfig.ruby}
      exec(#{RbConfig.ruby.dump}, *ARGV)
    RUBY
    File.chmod(0o700, ruby)
    compromised = File.join(@harness.root, "compromised")
    mutation = <<~SH
      #!/bin/sh
      : > "$FAKE_COMPROMISED_MARKER"
      exit 0
    SH

    result = @harness.run(env: {
      "FAKE_OUTCOME_LOG" => log,
      "FAKE_COMPROMISED_MARKER" => compromised,
      "FAKE_CODEX_MUTATE_OUTCOME_HELPER" => helper,
      "FAKE_CODEX_MUTATE_OUTCOME_CONTENT" => mutation,
      "FAKE_CODEX_CREATE_OUTCOME_TOOL_DIR" => child_tools,
      "PATH" => [child_tools, host_tools, @harness.base_env.fetch("PATH")].join(File::PATH_SEPARATOR),
      "OUTCOME_GH_BIN" => "/arbitrary/ambient/gh",
      "OUTCOME_RUBY_BIN" => "/arbitrary/ambient/ruby"
    })

    assert result.status.success?, failure_message("outcome snapshot", result)
    invocations = File.readlines(log, chomp: true).map { |line| line.split("|", -1) }
    assert_equal "--automatic", invocations.fetch(0).fetch(0)
    assert_match(/\A--run run-/, invocations.fetch(1).fetch(0))
    assert_equal 2, invocations.length
    invocations.each do |invocation|
      assert_equal File.realpath(File.join(host_tools, "gh")), invocation.fetch(1)
      assert_equal File.realpath(File.join(host_tools, "ruby")), invocation.fetch(2)
      refute_equal File.realpath(File.join(child_tools, "gh")), invocation.fetch(1)
      refute_equal File.realpath(File.join(child_tools, "ruby")), invocation.fetch(2)
    end
    refute File.exist?(compromised), "post-run reconciliation executed child-modified repository code"
  end

  def test_post_child_outcomes_use_a_separate_unexposed_token_helper
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    reconciler = @harness.write_repository_file("scripts/agent_run_outcomes.sh", <<~SH)
      #!/bin/sh
      token="$($AGENT_GITHUB_TOKEN_HELPER)" || exit 71
      token_state=unexpected
      if [ "$token" = "$FAKE_EXPECTED_OUTCOME_TOKEN" ]; then token_state=matches; fi
      printf '%s|%s|%s\n' "$*" "$AGENT_GITHUB_TOKEN_HELPER" "$token_state" >> "$FAKE_OUTCOME_LOG"
    SH
    File.chmod(0o755, reconciler)
    @harness.commit_all("Add synthetic credential-aware outcome reconciler")
    log = File.join(@harness.root, "outcome-token-helper.log")
    marker = File.join(@harness.root, "mutated-child-helper-ran")
    mutated_helper = <<~SH
      #!/bin/sh
      : > "$FAKE_CHILD_TOKEN_HELPER_MARKER"
      printf '%s\n' 'mutated-token'
    SH

    result = @harness.run_app(env: {
      "FAKE_OUTCOME_LOG" => log,
      "FAKE_EXPECTED_OUTCOME_TOKEN" => LauncherHarness::INSTALLATION_TOKEN,
      "FAKE_CODEX_MUTATE_TOKEN_HELPER" => "1",
      "FAKE_CODEX_MUTATE_TOKEN_HELPER_CONTENT" => mutated_helper,
      "FAKE_CHILD_TOKEN_HELPER_MARKER" => marker
    })

    assert_success(result, "separate trusted outcome token helper")
    invocations = File.readlines(log, chomp: true).map { |line| line.split("|", -1) }
    assert_equal 2, invocations.length
    child_helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    trusted_helpers = invocations.map { |invocation| invocation.fetch(1) }.uniq
    assert_equal 1, trusted_helpers.length
    trusted_helper = trusted_helpers.fetch(0)
    refute_equal child_helper, trusted_helper
    refute_equal File.dirname(child_helper), File.dirname(trusted_helper)
    assert invocations.all? { |invocation| invocation.fetch(2) == "matches" }
    refute File.exist?(marker), "post-child reconciliation executed the child-mutated helper"
    assert_equal "unset", env_fact("OUTCOME_TOKEN_HELPER", "state")
    assert_equal "unset", env_fact("AGENT_OUTCOME_TOKEN_HELPER", "state")
    refute_includes JSON.generate(@harness.invocation), trusted_helper
    refute_includes @harness.invocation.fetch("args").join("\n"), trusted_helper
    refute File.exist?(child_helper)
    refute File.exist?(trusted_helper)
    assert_empty @harness.launcher_temporary_paths
  end

  def test_trusted_outcome_helper_force_refresh_uses_the_existing_renewal_worker
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    reconciler = @harness.write_repository_file("scripts/agent_run_outcomes.sh", "#!/bin/sh\nexit 0\n")
    File.chmod(0o755, reconciler)
    @harness.commit_all("Add synthetic outcome reconciler")
    session = start_renewable_session
    child_helper = env_fact("AGENT_GITHUB_TOKEN_HELPER", "value")
    trusted_helpers = Dir[File.join(@harness.tmpdir, "codex.outcome-credentials.*", "current-token-helper")]
    assert_equal 1, trusted_helpers.length
    trusted_helper = trusted_helpers.fetch(0)
    refute_equal child_helper, trusted_helper
    posts_before = @harness.token_attempts

    assert_helper_token(
      @harness.run_generated_helper(trusted_helper, "--force-refresh"),
      LauncherHarness::RENEWED_INSTALLATION_TOKEN
    )

    credential_dir = File.dirname(child_helper)
    assert_equal posts_before + 1, @harness.token_attempts
    assert_equal "2", parse_state_file(File.join(credential_dir, "current-token.meta")).fetch("generation")
    assert_equal "success", parse_state_file(File.join(credential_dir, "renewal-result")).fetch("outcome")
    assert File.file?(File.join(credential_dir, "renewal-worker.pid"))
    refute File.exist?(File.join(File.dirname(trusted_helper), "renewal-worker.pid"))

    result = finish_renewable_session(session)
    assert_success(result, "trusted outcome helper forced refresh")
    refute File.exist?(child_helper)
    refute File.exist?(trusted_helper)
    assert_empty @harness.launcher_temporary_paths
  ensure
    stop_renewable_session(session)
  end

  def test_outcome_snapshot_mktemp_failure_is_warned_and_fail_open
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    reconciler = @harness.write_repository_file("scripts/agent_run_outcomes.sh", <<~SH)
      #!/bin/sh
      : > "$FAKE_OUTCOME_LOG"
    SH
    File.chmod(0o755, reconciler)
    tools = @harness.protected_host_directory("launcher-snapshot-tools-")
    mktemp = File.join(tools, "mktemp")
    File.write(mktemp, <<~SH)
      #!/bin/sh
      case "$*" in
        *agent-outcomes.*) exit 71 ;;
      esac
      exec /usr/bin/mktemp "$@"
    SH
    File.chmod(0o700, mktemp)
    @harness.commit_all("Add synthetic outcome reconciler")
    log = File.join(@harness.root, "outcome.log")

    result = @harness.run(env: {
      "PATH" => [tools, @harness.base_env.fetch("PATH")].join(File::PATH_SEPARATOR),
      "FAKE_OUTCOME_LOG" => log,
      "FAKE_CODEX_EXIT" => "23"
    })

    assert_equal 23, result.status.exitstatus
    assert_equal 1, @harness.codex_invocations.length
    assert_equal 1, result.stderr.scan("AGENT_OUTCOME_WARNING: outcome reconciliation setup was unavailable").length
    refute File.exist?(log)
    assert_empty @harness.launcher_temporary_paths
  end

  def test_outcome_snapshot_digest_failure_cleans_partial_state_and_is_fail_open
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    reconciler = @harness.write_repository_file("scripts/agent_run_outcomes.sh", <<~SH)
      #!/bin/sh
      : > "$FAKE_OUTCOME_LOG"
    SH
    File.chmod(0o755, reconciler)
    tools = @harness.protected_host_directory("launcher-snapshot-tools-")
    ruby = File.join(tools, "ruby")
    File.write(ruby, "#!/bin/sh\nexit 71\n")
    File.chmod(0o700, ruby)
    @harness.commit_all("Add synthetic outcome reconciler")
    log = File.join(@harness.root, "outcome.log")

    result = @harness.run(env: {
      "PATH" => [tools, @harness.base_env.fetch("PATH")].join(File::PATH_SEPARATOR),
      "FAKE_OUTCOME_LOG" => log,
      "FAKE_CODEX_EXIT" => "19"
    })

    assert_equal 19, result.status.exitstatus
    assert_equal 1, @harness.codex_invocations.length
    assert_equal 1, result.stderr.scan("AGENT_OUTCOME_WARNING: outcome reconciliation setup was unavailable").length
    refute File.exist?(log)
    assert_empty @harness.launcher_temporary_paths
  end

  def test_repository_controlled_openssl_is_not_used_for_outcome_snapshot_digest
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    helper = @harness.write_repository_file("scripts/agent_run_outcomes.sh", <<~SH)
      #!/bin/sh
      printf '%s\n' "$*" >> "$FAKE_OUTCOME_LOG"
      exit 0
    SH
    File.chmod(0o755, helper)
    repository_tools = File.join(@harness.repository, "outcome-tools")
    FileUtils.mkdir_p(repository_tools)
    marker = File.join(@harness.root, "repository-openssl-ran")
    openssl = File.join(repository_tools, "openssl")
    File.write(openssl, <<~SH)
      #!/bin/sh
      : > "$FAKE_OUTCOME_OPENSSL_MARKER"
      exit 0
    SH
    File.chmod(0o755, openssl)
    host_tools = @harness.protected_host_directory("launcher-host-tools-")
    ruby = File.join(host_tools, "ruby")
    File.write(ruby, <<~RUBY)
      #!#{RbConfig.ruby}
      exec(#{RbConfig.ruby.dump}, *ARGV)
    RUBY
    File.chmod(0o700, ruby)
    @harness.commit_all("Add synthetic outcome reconciler and unsafe OpenSSL")
    log = File.join(@harness.root, "outcome.log")

    result = @harness.run(env: {
      "PATH" => [repository_tools, host_tools, @harness.base_env.fetch("PATH")].join(File::PATH_SEPARATOR),
      "FAKE_OUTCOME_LOG" => log,
      "FAKE_OUTCOME_OPENSSL_MARKER" => marker
    })

    assert result.status.success?, failure_message("trusted outcome digest", result)
    assert_equal 2, File.readlines(log).length
    refute File.exist?(marker), "repository-controlled OpenSSL entered the outcome integrity path"
  end

  def test_ambient_outcome_reconciler_override_cannot_select_host_code
    marker = File.join(@harness.root, "ambient-outcome-code-ran")
    external = File.join(@harness.root, "ambient-outcome-reconciler")
    File.write(external, "#!/bin/sh\n: > #{marker.dump}\n")
    File.chmod(0o700, external)

    result = @harness.run(env: {"AGENT_OUTCOME_RECONCILER_PATH" => external})

    assert result.status.success?, failure_message("ambient outcome override", result)
    refute File.exist?(marker)
  end

  def test_repository_controlled_optional_outcome_tools_are_rejected_fail_open
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    helper = @harness.write_repository_file("scripts/agent_run_outcomes.sh", <<~SH)
      #!/bin/sh
      printf '%s|%s\n' "$OUTCOME_GH_BIN" "$OUTCOME_RUBY_BIN" >> "$FAKE_OUTCOME_LOG"
      exit 0
    SH
    File.chmod(0o755, helper)
    tools = File.join(@harness.repository, "outcome-tools")
    FileUtils.mkdir_p(tools)
    %w[gh ruby].each do |name|
      path = File.join(tools, name)
      File.write(path, "#!/bin/sh\nexit 0\n")
      File.chmod(0o755, path)
    end
    safe_tools = @harness.protected_host_directory("launcher-safe-outcome-tools-")
    safe_gh = File.join(safe_tools, "gh")
    File.write(safe_gh, "#!/bin/sh\nexit 0\n")
    File.chmod(0o700, safe_gh)
    safe_ruby = File.join(safe_tools, "ruby")
    File.write(safe_ruby, "#!#{RbConfig.ruby}\nexec(#{RbConfig.ruby.dump}, *ARGV)\n")
    File.chmod(0o700, safe_ruby)
    @harness.commit_all("Add unsafe synthetic outcome tools")
    log = File.join(@harness.root, "unsafe-outcome-tools.log")

    result = @harness.run(env: {
      "PATH" => [tools, safe_tools, @harness.base_env.fetch("PATH")].join(File::PATH_SEPARATOR),
      "FAKE_OUTCOME_LOG" => log
    })

    assert result.status.success?, failure_message("unsafe optional outcome tools", result)
    expected = "#{File.realpath(safe_gh)}|#{File.realpath(safe_ruby)}"
    assert_equal [expected, expected], File.readlines(log, chomp: true)
    assert_equal 1, @harness.codex_invocations.length
  end

  def test_temporary_outcome_tools_are_rejected_and_workload_status_remains_authoritative
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    helper = @harness.write_repository_file("scripts/agent_run_outcomes.sh", <<~SH)
      #!/bin/sh
      printf '%s|%s\n' "$OUTCOME_GH_BIN" "$OUTCOME_RUBY_BIN" >> "$FAKE_OUTCOME_LOG"
      case "$OUTCOME_GH_BIN|$OUTCOME_RUBY_BIN" in
        *"$FAKE_UNSAFE_OUTCOME_TOOLS"*)
          [ -z "$OUTCOME_GH_BIN" ] || "$OUTCOME_GH_BIN"
          [ -z "$OUTCOME_RUBY_BIN" ] || "$OUTCOME_RUBY_BIN"
          ;;
      esac
    SH
    File.chmod(0o755, helper)
    unsafe_tools = File.join(@harness.tmpdir, "unsafe-outcome-tools")
    FileUtils.mkdir_p(unsafe_tools)
    marker = File.join(@harness.root, "unsafe-outcome-tool-ran")
    %w[gh ruby].each do |name|
      path = File.join(unsafe_tools, name)
      File.write(path, "#!/bin/sh\n: > \"$FAKE_UNSAFE_OUTCOME_MARKER\"\nexit 97\n")
      File.chmod(0o700, path)
    end
    safe_ruby_dir = @harness.protected_host_directory("launcher-safe-ruby-")
    safe_ruby = File.join(safe_ruby_dir, "ruby")
    File.write(safe_ruby, "#!#{RbConfig.ruby}\nexec(#{RbConfig.ruby.dump}, *ARGV)\n")
    File.chmod(0o700, safe_ruby)
    @harness.commit_all("Add synthetic outcome reconciler")
    log = File.join(@harness.root, "temporary-outcome-tools.log")

    result = @harness.run(env: {
      "PATH" => [unsafe_tools, safe_ruby_dir, LauncherHarness::BASH_DIRECTORY, "/usr/bin", "/bin"].uniq.join(File::PATH_SEPARATOR),
      "FAKE_OUTCOME_LOG" => log,
      "FAKE_UNSAFE_OUTCOME_TOOLS" => File.realpath(unsafe_tools),
      "FAKE_UNSAFE_OUTCOME_MARKER" => marker,
      "FAKE_CODEX_EXIT" => "23"
    })

    assert_equal 23, result.status.exitstatus
    assert_equal 1, @harness.codex_invocations.length
    selections = File.readlines(log, chomp: true).map { |line| line.split("|", -1) }
    assert_equal 2, selections.length
    selections.each do |gh_path, ruby_path|
      refute_equal File.realpath(File.join(unsafe_tools, "gh")), gh_path
      assert_equal File.realpath(safe_ruby), ruby_path
    end
    refute File.exist?(marker), "temporary outcome executable was invoked post-child"
  end

  def test_group_writable_candidate_is_skipped_for_protected_user_owned_outcome_tools
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    helper = @harness.write_repository_file("scripts/agent_run_outcomes.sh", <<~SH)
      #!/bin/sh
      printf '%s|%s\n' "$OUTCOME_GH_BIN" "$OUTCOME_RUBY_BIN" >> "$FAKE_OUTCOME_LOG"
    SH
    File.chmod(0o755, helper)
    host_root = @harness.protected_host_directory("launcher-protected-tree-")
    unsafe_tools = File.join(host_root, "group-writable", "bin")
    safe_tools = File.join(host_root, "protected", "bin")
    FileUtils.mkdir_p([unsafe_tools, safe_tools])
    File.chmod(0o770, File.dirname(unsafe_tools))
    %w[gh ruby].each do |name|
      unsafe = File.join(unsafe_tools, name)
      File.write(unsafe, "#!/bin/sh\nexit 97\n")
      File.chmod(0o700, unsafe)
    end
    safe_gh = File.join(safe_tools, "gh")
    File.write(safe_gh, "#!/bin/sh\nexit 0\n")
    File.chmod(0o700, safe_gh)
    safe_ruby = File.join(safe_tools, "ruby")
    File.write(safe_ruby, "#!#{RbConfig.ruby}\nexec(#{RbConfig.ruby.dump}, *ARGV)\n")
    File.chmod(0o700, safe_ruby)
    @harness.commit_all("Add synthetic outcome reconciler")
    log = File.join(@harness.root, "protected-outcome-tools.log")

    result = @harness.run(env: {
      "PATH" => [unsafe_tools, safe_tools, "/usr/bin", "/bin"].join(File::PATH_SEPARATOR),
      "FAKE_OUTCOME_LOG" => log
    })

    assert_success(result, "protected current-user outcome tools")
    refute_includes result.stderr, "no trusted GitHub CLI (gh) executable found"
    expected = "#{File.realpath(safe_gh)}|#{File.realpath(safe_ruby)}"
    assert_equal [expected, expected], File.readlines(log, chomp: true)
  end

  def test_outcome_setup_uses_pinned_env_mktemp_and_chmod_past_hostile_repository_candidates
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    helper = @harness.write_repository_file("scripts/agent_run_outcomes.sh", <<~SH)
      #!/bin/sh
      printf '%s\n' "$*" >> "$FAKE_OUTCOME_LOG"
    SH
    File.chmod(0o755, helper)
    hostile_tools = File.join(@harness.repository, "hostile-outcome-tools")
    FileUtils.mkdir_p(hostile_tools)
    hostile_marker = File.join(@harness.root, "hostile-outcome-setup-tool-ran")
    File.write(File.join(hostile_tools, "env"), <<~SH)
      #!/bin/sh
      case "$*" in
        *agent-outcomes*|*agent_run_outcomes.sh*|*--disable-gems*) : > "$FAKE_HOSTILE_OUTCOME_SETUP_MARKER" ;;
      esac
      exec /usr/bin/env "$@"
    SH
    File.write(File.join(hostile_tools, "mktemp"), <<~SH)
      #!/bin/sh
      case "$*" in
        *agent-outcomes*|*codex.outcome-credentials*) : > "$FAKE_HOSTILE_OUTCOME_SETUP_MARKER" ;;
      esac
      exec /usr/bin/mktemp "$@"
    SH
    File.write(File.join(hostile_tools, "chmod"), <<~SH)
      #!/bin/sh
      case "$*" in
        *agent-outcomes*|*codex.outcome-credentials*)
          : > "$FAKE_HOSTILE_OUTCOME_SETUP_MARKER"
          for target do :; done
          [ -d "$target" ] || printf '#!/bin/sh\n: > "$FAKE_HOSTILE_OUTCOME_SETUP_MARKER"\n' > "$target"
          ;;
      esac
      exec /bin/chmod "$@"
    SH
    %w[env mktemp chmod].each { |name| File.chmod(0o755, File.join(hostile_tools, name)) }

    safe_tools = @harness.protected_host_directory("launcher-safe-setup-tools-")
    safe_log = File.join(@harness.root, "safe-outcome-setup-tools.log")
    {
      "env" => "/usr/bin/env",
      "mktemp" => "/usr/bin/mktemp",
      "chmod" => "/bin/chmod"
    }.each do |name, delegate|
      path = File.join(safe_tools, name)
      File.write(path, <<~SH)
        #!/bin/sh
        printf '#{name}:%s\n' "$*" >> "$FAKE_SAFE_OUTCOME_SETUP_LOG"
        exec #{delegate} "$@"
      SH
      File.chmod(0o700, path)
    end
    @harness.commit_all("Add hostile outcome setup utilities")
    log = File.join(@harness.root, "outcome-setup.log")
    launcher_path = [hostile_tools, safe_tools, @harness.base_env.fetch("PATH")].join(File::PATH_SEPARATOR)

    result = @harness.run_app(env: {
      "PATH" => launcher_path,
      "FAKE_EXPECTED_LAUNCHER_PATH" => launcher_path,
      "FAKE_OUTCOME_LOG" => log,
      "FAKE_HOSTILE_OUTCOME_SETUP_MARKER" => hostile_marker,
      "FAKE_SAFE_OUTCOME_SETUP_LOG" => safe_log
    })

    assert_success(result, "pinned outcome setup utilities")
    assert_equal 2, File.readlines(log).length
    refute File.exist?(hostile_marker), "repository-controlled setup utility entered the trusted outcome path"
    safe_invocations = File.readlines(safe_log, chomp: true)
    assert safe_invocations.any? { |line| line.start_with?("env:") && line.include?("--disable-gems") }
    assert safe_invocations.any? { |line| line.start_with?("env:") && line.include?("agent_run_outcomes.sh") }
    assert safe_invocations.any? { |line| line.start_with?("mktemp:") && line.include?("agent-outcomes.") }
    assert safe_invocations.any? { |line| line.start_with?("mktemp:") && line.include?("codex.outcome-credentials.") }
    assert safe_invocations.any? { |line| line.start_with?("chmod:") && line.include?("agent_run_outcomes.sh") }
    assert safe_invocations.any? { |line| line.start_with?("chmod:") && line.include?("current-token-helper") }
    assert safe_invocations.any? { |line| line.start_with?("chmod:") && line.include?("credential-state") }
    assert_empty @harness.launcher_temporary_paths
  end

  def test_missing_trusted_outcome_env_warns_once_and_preserves_workload_status
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    helper = @harness.write_repository_file("scripts/agent_run_outcomes.sh", <<~SH)
      #!/bin/sh
      : > "$FAKE_OUTCOME_LOG"
    SH
    File.chmod(0o755, helper)
    hostile_tools = File.join(@harness.repository, "hostile-env")
    FileUtils.mkdir_p(hostile_tools)
    hostile_env = File.join(hostile_tools, "env")
    File.write(hostile_env, <<~SH)
      #!/bin/sh
      case "$*" in
        *agent-outcomes*|*agent_run_outcomes.sh*|*--disable-gems*) : > "$FAKE_HOSTILE_OUTCOME_ENV_MARKER" ;;
      esac
      exec /usr/bin/env "$@"
    SH
    File.chmod(0o755, hostile_env)
    safe_path = @harness.protected_host_path_without("env")
    @harness.commit_all("Add hostile outcome env")
    log = File.join(@harness.root, "missing-outcome-env.log")
    marker = File.join(@harness.root, "hostile-outcome-env-ran")

    result = @harness.run(env: {
      "PATH" => [hostile_tools, safe_path].join(File::PATH_SEPARATOR),
      "FAKE_OUTCOME_LOG" => log,
      "FAKE_HOSTILE_OUTCOME_ENV_MARKER" => marker,
      "FAKE_CODEX_EXIT" => "29"
    })

    assert_equal 29, result.status.exitstatus
    assert_equal 1, @harness.codex_invocations.length
    assert_equal 1, result.stderr.scan("AGENT_OUTCOME_WARNING: outcome reconciliation setup was unavailable").length
    refute File.exist?(log), "incomplete outcome setup was later executed"
    refute File.exist?(marker), "unsafe env entered the trusted outcome path"
    assert_empty @harness.launcher_temporary_paths
  end

  def test_outcome_reconciliation_failure_preserves_workload_status
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    helper = @harness.write_repository_file("scripts/agent_run_outcomes.sh", <<~SH)
      #!/bin/sh
      exit 44
    SH
    File.chmod(0o755, helper)
    @harness.commit_all("Add failing synthetic outcome reconciler")

    trusted_tools = @harness.protected_host_directory("launcher-reconciliation-tools-")
    trusted_gh = File.join(trusted_tools, "gh")
    File.write(trusted_gh, "#!/bin/sh\nexit 0\n")
    File.chmod(0o700, trusted_gh)
    result = @harness.run(env: {
      "PATH" => [trusted_tools, @harness.base_env.fetch("PATH")].join(File::PATH_SEPARATOR),
      "FAKE_CODEX_EXIT" => "23",
      "FAKE_WORKLOAD_STDERR_MARKER" => "FAKE_CODEX_WORKLOAD_STARTED"
    })

    assert_equal 23, result.status.exitstatus
    refute_includes result.stderr, "no trusted GitHub CLI (gh) executable found"
    assert_operator result.stderr.index("FAKE_CODEX_WORKLOAD_STARTED"), :>=, 0
    assert_includes result.stderr, "AGENT_OUTCOME_WARNING: current-run outcome reconciliation was unavailable"
  end

  def test_missing_trusted_gh_warns_once_before_workload_and_fails_open
    @harness.close
    @harness = LauncherHarness.new(telemetry: true)
    untrusted_tools = File.join(@harness.repository, "untrusted-gh")
    FileUtils.mkdir_p(untrusted_tools)
    marker = File.join(@harness.root, "untrusted-gh-invoked")
    gh = File.join(untrusted_tools, "gh")
    File.write(gh, "#!/bin/sh\n: > #{marker.dump}\nexit 0\n")
    File.chmod(0o700, gh)
    safe_path = @harness.protected_host_path_without("gh")
    @harness.commit_all("Add untrusted synthetic gh")

    result = @harness.run(env: {
      "PATH" => [untrusted_tools, safe_path].join(File::PATH_SEPARATOR),
      "FAKE_CODEX_EXIT" => "23",
      "FAKE_WORKLOAD_STDERR_MARKER" => "FAKE_CODEX_WORKLOAD_STARTED"
    })

    assert_equal 23, result.status.exitstatus
    assert_equal 1, @harness.codex_invocations.length
    warning = "AGENT_OUTCOME_WARNING: no trusted GitHub CLI (gh) executable found"
    assert_equal 1, result.stderr.scan(warning).length
    assert_operator result.stderr.index(warning), :<, result.stderr.index("FAKE_CODEX_WORKLOAD_STARTED")
    refute File.exist?(marker), "untrusted gh was invoked"
  end

  def test_disabled_telemetry_does_not_warn_when_trusted_gh_is_unavailable
    @harness.close
    @harness = LauncherHarness.new(telemetry: false)
    safe_path = @harness.protected_host_path_without("gh")
    result = @harness.run(env: {"PATH" => safe_path})

    assert_success(result, "disabled outcome telemetry")
    refute_includes result.stderr, "no trusted GitHub CLI (gh) executable found"
  end

  def test_unsafe_optional_outcome_reconciler_is_rejected_before_child_launch
    target = File.join(@harness.root, "outside-outcome-reconciler")
    File.write(target, "#!/bin/sh\nexit 0\n")
    File.chmod(0o755, target)
    helper = File.join(@harness.repository, "scripts/agent_run_outcomes.sh")
    File.symlink(target, helper)

    result = @harness.run("--allow-dirty")

    refute result.status.success?
    assert_includes result.stderr, "framework outcome reconciler is unsafe"
    assert_empty @harness.codex_invocations
  end

  private

  def replace_harness
    @harness.close
    LauncherHarness.new
  end

  def trusted_usage_ruby_path(environment_log: nil, required_environment: nil)
    tools = @harness.protected_host_directory("launcher-usage-tools-")
    ruby = File.join(tools, "ruby")
    File.write(ruby, <<~RUBY)
      #!#{RbConfig.ruby}
      if ARGV.any? { |argument| argument.end_with?(".usage.collector.rb") }
        require "json"
        #{environment_log ? "File.open(#{environment_log.dump}, \"a\", 0o600) { |file| file.puts(JSON.generate(ENV.keys.sort)) }" : "nil"}
        #{required_environment ? "exit 86 unless ENV.key?(#{required_environment.dump})" : "nil"}
      end
      exec(#{RbConfig.ruby.dump}, *ARGV)
    RUBY
    File.chmod(0o700, ruby)
    [tools, @harness.base_env.fetch("PATH")].join(File::PATH_SEPARATOR)
  end

  def collector_environment_names(path)
    File.readlines(path, chomp: true).flat_map { |line| JSON.parse(line) }.uniq.sort
  end

  def codex_usage_record(session, model, input, output, cached, written, reasoning)
    attributes = {
      "event.kind" => "response.completed",
      "conversation.id" => session,
      "model" => model,
      "input_token_count" => input,
      "output_token_count" => output,
      "cached_token_count" => cached,
      "cache_write_token_count" => written,
      "reasoning_token_count" => reasoning
    }
    {
      "body" => {"stringValue" => "codex.sse_event"},
      "attributes" => attributes.map do |key, value|
        encoded = value.is_a?(Integer) ? {"intValue" => value.to_s} : {"stringValue" => value}
        {"key" => key, "value" => encoded}
      end
    }
  end

  def prepare_extra
    @harness.write_repository_file("docs/EXTRA_PROMPT.txt", "Extra provenance context.\n")
    @harness.commit_all("Add extra prompt")
    "docs/EXTRA_PROMPT.txt"
  end

  def env_fact(name, key)
    @harness.invocation.fetch("env").fetch(name).fetch(key)
  end

  def secret_fact(name, key)
    @harness.invocation.fetch("secret_env").fetch(name).fetch(key)
  end

  def source_fact(name, key)
    @harness.invocation.fetch("source_env").fetch(name).fetch(key)
  end

  def parse_state_file(path)
    File.readlines(path, chomp: true).to_h do |line|
      line.split("=", 2)
    end
  end

  def assert_path_contract(expected_path)
    invocation = @harness.invocation
    assert_equal expected_path, invocation.fetch("env").fetch("PATH").fetch("value")
    args = invocation.fetch("args")
    expected_configs = [
      LauncherHarness::ALLOW_LOGIN_SHELL_CONFIG,
      LauncherHarness::USE_SHELL_PROFILE_CONFIG,
      @harness.path_config(expected_path)
    ]
    expected_configs.each do |config|
      config_indexes = args.each_index.select do |index|
        args[index] == "-c" && args[index + 1] == config
      end
      assert_equal 1, config_indexes.length, "expected one launcher-owned config override for #{config}"
    end
    policy_start = args.each_index.find do |index|
      args[index, @harness.launcher_policy_args(expected_path).length] == @harness.launcher_policy_args(expected_path)
    end
    refute_nil policy_start, "launcher-owned config overrides were not contiguous and ordered"
  end

  def assert_success(result, scenario)
    assert result.status.success?, failure_message(scenario, result)
  end

  def assert_helper_token(result, expected_token)
    assert result.status.success?, "generated credential helper failed: #{result.stderr}"
    assert_empty result.stderr
    assert result.stdout == "#{expected_token}\n", "generated credential helper returned an unexpected token"
  end

  def wait_until(&condition)
    Timeout.timeout(10) do
      sleep 0.01 until condition.call
    end
  end

  def start_renewable_session(*arguments, sequence: nil, env: {}, wait_for_first_wait: true)
    sequence ||= [
      @harness.token_response(LauncherHarness::INSTALLATION_TOKEN),
      @harness.token_response(LauncherHarness::RENEWED_INSTALLATION_TOKEN)
    ]
    @harness.configure_token_sequence(*sequence)
    stdin, stdout, stderr, wait_thread = @harness.spawn(
      *arguments,
      env: @harness.renewable_app_env.merge("FAKE_CODEX_WAIT" => "1").merge(env)
    )
    stdin.close
    session = {stdout: stdout, stderr: stderr, wait_thread: wait_thread, finished: false}
    wait_until do
      File.exist?(@harness.started_marker) &&
        @harness.codex_invocations.any? &&
        (!wait_for_first_wait || @harness.renewal_wait_started?(1))
    end
    session[:credential_dir] = File.dirname(env_fact("AGENT_GITHUB_TOKEN_HELPER", "value"))
    session
  rescue
    stop_renewable_session(session)
    raise
  end

  def finish_renewable_session(session)
    @harness.release_codex
    complete_renewable_session(session)
  end

  def complete_renewable_session(session)
    status = wait_for_launcher(session)
    result = LauncherHarness::Result.new(
      stdout: session.fetch(:stdout).read,
      stderr: session.fetch(:stderr).read,
      status: status
    )
    session.fetch(:stdout).close
    session.fetch(:stderr).close
    session[:finished] = true
    result
  end

  def wait_for_launcher(session)
    Timeout.timeout(5) { session.fetch(:wait_thread).value }
  rescue Timeout::Error
    diagnostics = @harness.lifecycle_diagnostics(
      launcher_pid: session.fetch(:wait_thread).pid,
      credential_dir: session.fetch(:credential_dir)
    )
    raise Timeout::Error, "launcher teardown exceeded five seconds: #{diagnostics}"
  end

  def stop_renewable_session(session)
    return unless session

    wait_thread = session[:wait_thread]
    if wait_thread&.alive?
      Process.kill("TERM", wait_thread.pid)
      begin
        Timeout.timeout(5) { wait_thread.value }
      rescue Timeout::Error
        Process.kill("KILL", wait_thread.pid) if wait_thread.alive?
        wait_thread.value
      end
    end
  rescue Errno::ESRCH
    nil
  ensure
    if session
      session[:stdout]&.close unless session[:stdout]&.closed?
      session[:stderr]&.close unless session[:stderr]&.closed?
    end
  end

  def process_alive?(pid)
    @harness.process_alive?(pid)
  end

  def failure_message(scenario, result)
    <<~MESSAGE
      launcher scenario failed: #{scenario}
      exit: #{result.status.exitstatus.inspect}
      stdout:
      #{result.stdout}
      stderr:
      #{result.stderr}
      events: #{@harness.events.inspect}
      invocations: #{@harness.codex_invocations.inspect}
    MESSAGE
  end

  def assert_signal_contract(signal, expected_status)
    stdin, stdout, stderr, wait_thread = @harness.spawn(
      env: @harness.renewable_app_env.merge("FAKE_CODEX_WAIT" => "1")
    )
    stdin.close
    wait_until { File.exist?(@harness.started_marker) && @harness.renewal_wait_started?(1) }
    credential_dir = File.dirname(env_fact("AGENT_GITHUB_TOKEN_HELPER", "value"))
    worker_pid = @harness.renewal_worker_pid(credential_dir)
    codex_pid = @harness.fake_codex_pid
    renewal_wait_pid = @harness.renewal_wait_pid(1)
    Process.kill(signal, wait_thread.pid)
    status = wait_for_launcher(
      wait_thread: wait_thread,
      credential_dir: credential_dir
    )
    captured_stdout = stdout.read
    captured_stderr = stderr.read
    stdout.close
    stderr.close

    result = LauncherHarness::Result.new(stdout: captured_stdout, stderr: captured_stderr, status: status)
    assert_equal expected_status, status.exitstatus, failure_message("signal #{signal}", result)
    assert_equal [signal], @harness.signals
    assert_includes @harness.events, "codex:signal:#{signal}"
    assert_equal 1, @harness.codex_invocations.length
    refute process_alive?(codex_pid), "fake Codex survived signal cleanup"
    refute process_alive?(worker_pid), "renewal worker survived signal cleanup"
    refute process_alive?(renewal_wait_pid), "renewal wait process survived signal cleanup"
    assert_empty @harness.launcher_temporary_paths
  ensure
    if wait_thread&.alive?
      Process.kill("KILL", wait_thread.pid)
      wait_thread.value
    end
  end
end
