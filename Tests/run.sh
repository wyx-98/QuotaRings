#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "$PWD/.quota-tests.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
export TMPDIR="$work" HOME="$work" CFFIXED_USER_HOME="$work" MACOSX_DEPLOYMENT_TARGET=14.0

swiftc -parse-as-library -D QUOTA_RINGS_TESTS -module-cache-path "$work/modules" \
  Sources/Shared/QuotaShared.swift \
  Sources/QuotaRings/{HTTP,QuotaModels,QuotaConfig,BatteryProvider,CodexProvider,AntigravityProvider}.swift \
  Sources/QuotaRings/{GrokProvider,MiniMaxProvider,DeepSeekProvider,ProviderFactory,QuotaStore}.swift \
  Sources/QuotaRingsWidget/*.swift Tests/{WidgetTests,ProviderTests}.swift -o "$work/tests"

# 不继承真实配置、密钥、Shell 启动文件或应用组。
run_tests() {
  env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$work" ZDOTDIR="$work" TMPDIR="$work" \
    CFFIXED_USER_HOME="$work" QUOTA_RINGS_CONFIG="$work/config.json" SHELL=/bin/zsh "$@"
}

run_tests DEEPSEEK_API_KEY="  " ANTHROPIC_API_KEY=mock-private "$work/tests"
cat > "$work/.zshrc" <<'ZSH'
[[ -o interactive && -o login && ! -o monitor ]] || exit 1
print "Welcome to zsh"
export DEEPSEEK_API_KEY=sk-test
ZSH
for attempt in 1 2 3; do
  run_tests "$work/tests" sk-test
done

# 启动和退出都可能打印文本，启动横幅甚至可能包含 NUL。
printf '%s\n' 'print "Goodbye"' > "$work/.zlogout"
printf '%s\n' "printf '\0noise\0'" 'export DEEPSEEK_API_KEY="  sk-test  "' > "$work/.zshrc"
run_tests DEEPSEEK_API_KEY="" "$work/tests" sk-test
run_tests SHELL=/bin/bash "$work/tests" sk-test
printf '%s\n' 'print "Welcome"' > "$work/.zshrc"
run_tests "$work/tests" ""
run_tests DEEPSEEK_API_KEY=sk-env "$work/tests" sk-env
printf '%s\n' 'export DEEPSEEK_API_KEY=sk-bashrc' > "$work/.bashrc"
run_tests SHELL=/bin/bash "$work/tests" sk-bashrc
printf '%s\n' 'export DEEPSEEK_API_KEY=sk-profile' > "$work/.bash_profile"
run_tests SHELL=/bin/bash "$work/tests" sk-profile
