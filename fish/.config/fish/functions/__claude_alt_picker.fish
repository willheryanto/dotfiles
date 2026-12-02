function __claude_alt_picker --description "Build a Claude Code modelPicker settings file from a backend's /v1/models" --argument-names base_url token out_file behaves_as source_label
    # Writes {"modelPicker": {...}} to $out_file for use with `claude --settings`.
    #   claude-* ids: sent with dashes (claude-opus-4.5 -> claude-opus-4-5) so Claude Code
    #                 recognizes them natively; kiro-gateway normalizes back to dots.
    #   other ids:    sent verbatim, mapped via behavesAs to a model Claude Code knows so
    #                 it's offered in /model and gets sane client-side defaults.
    # On fetch failure the previous file (if any) is kept, so the picker survives outages.
    set -l raw (mktemp)
    set -l new (mktemp)

    if curl -fsS -m 8 "$base_url/v1/models" -H "Authorization: Bearer $token" -o $raw 2>/dev/null
        and jq -e --arg behaves "$behaves_as" --arg src "$source_label" '
            def credits: if (.credit_multiplier | type) == "number"
                then " · \(.credit_multiplier * 100 | round / 100 | tostring)x \(.rate_unit // "credit")s"
                else "" end;
            [.data[]? | select((.id | type) == "string" and (.id | length) > 0)] | unique_by(.id) as $models
            | if ($models | length) == 0 then error("no models") else . end
            | {modelPicker: {
                replaceBuiltInOptions: true,
                options: [ $models[] as $m | $m.id as $id | ($m | credits) as $cr
                  | if ($id | test("^claude-"))
                    then {model: ($id | gsub("[.]"; "-")), label: $id, description: "via \($src)\($cr)"}
                    else {model: $id, label: ($id | split("/") | last), description: "via \($src) (as \($behaves))\($cr)", behavesAs: $behaves}
                    end ]
              }}' $raw >$new 2>/dev/null
        mv $new $out_file
        rm -f $raw
        return 0
    end

    rm -f $raw $new
    if test -f $out_file
        echo "claude-alt: couldn't refresh model list from $base_url; using cached picker" >&2
        return 0
    end
    echo "claude-alt: couldn't fetch model list from $base_url; /model will show built-in options only" >&2
    return 1
end
