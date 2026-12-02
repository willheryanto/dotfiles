function claude-kiro --description "Claude Code routed through kiro-gateway, with separate history"
    # Overridable via environment:
    #   KIRO_GATEWAY_DIR  gateway repo (source of PROXY_API_KEY in .env)
    #   KIRO_GATEWAY_URL  gateway base URL
    #   KIRO_GATEWAY_KEY  proxy API key (skips reading .env)
    set -l gateway_dir ~/ghq/github.com/willheryanto/kiro-gateway
    set -q KIRO_GATEWAY_DIR; and set gateway_dir $KIRO_GATEWAY_DIR

    set -l gateway_url http://127.0.0.1:8000
    set -q KIRO_GATEWAY_URL; and set gateway_url $KIRO_GATEWAY_URL

    set -l key
    if set -q KIRO_GATEWAY_KEY
        set key $KIRO_GATEWAY_KEY
    else if test -f $gateway_dir/.env
        set -l line (grep -E '^\s*PROXY_API_KEY\s*=' $gateway_dir/.env | tail -n 1)
        set key (string replace -r '^\s*PROXY_API_KEY\s*=\s*' '' -- $line | string trim | string trim -c '"\'')
    end

    if test -z "$key"
        echo "claude-kiro: no proxy key found. Set PROXY_API_KEY in $gateway_dir/.env or export KIRO_GATEWAY_KEY." >&2
        return 1
    end

    if not curl -fsS -m 2 -o /dev/null $gateway_url/health 2>/dev/null
        echo "claude-kiro: gateway not reachable at $gateway_url (start it with: python main.py)" >&2
        return 1
    end

    set -l config_dir ~/.claude-kiro
    mkdir -p $config_dir
    set -l picker $config_dir/model-picker.json
    __claude_alt_picker $gateway_url $key $picker claude-opus-5-5 kiro

    set -lx CLAUDE_CONFIG_DIR $config_dir
    set -lx ANTHROPIC_BASE_URL $gateway_url
    set -lx ANTHROPIC_AUTH_TOKEN $key
    set -lx ANTHROPIC_MODEL claude-opus-5-5
    set -lx ANTHROPIC_DEFAULT_OPUS_MODEL claude-opus-5-5
    set -lx ANTHROPIC_DEFAULT_SONNET_MODEL claude-sonnet-5
    set -lx ANTHROPIC_DEFAULT_HAIKU_MODEL claude-haiku-4-5
    set -lx CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC 1

    # Drop any real Anthropic key so it can't take precedence over the gateway token
    set -l extra
    test -f $picker; and set extra --settings $picker
    env -u ANTHROPIC_API_KEY claude $extra $argv
end
