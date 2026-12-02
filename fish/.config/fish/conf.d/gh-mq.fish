# Fish completion for the gh-mq GitHub CLI extension.

# gh's generated completion clears existing definitions when first loaded.
# Force it to load before adding extension-specific completions.
complete --do-complete 'gh ' >/dev/null 2>&1

function __fish_gh_mq_tokens
    commandline -opc
end

function __fish_gh_mq_is_active
    set -l tokens (__fish_gh_mq_tokens)
    test (count $tokens) -ge 2
    and test "$tokens[1]" = gh
    and test "$tokens[2]" = mq
end

function __fish_gh_mq_command
    set -l tokens (__fish_gh_mq_tokens)
    for token in $tokens[3..]
        if contains -- "$token" status enqueue dequeue cancel watch history completion
            echo "$token"
            return
        end
    end
    echo status
end

function __fish_gh_mq_at_command
    __fish_gh_mq_is_active; or return 1
    test (count (__fish_gh_mq_tokens)) -eq 2
end

function __fish_gh_mq_needs_interval
    test (__fish_gh_mq_command) = watch; or return 1
    set -l tokens (__fish_gh_mq_tokens)
    contains -- "$tokens[-1]" -i --interval
end

function __fish_gh_mq_needs_selector
    __fish_gh_mq_is_active; or return 1
    __fish_gh_mq_needs_interval; and return 1

    set -l tokens (__fish_gh_mq_tokens)
    set -l command (__fish_gh_mq_command)
    set -l skip_next 0

    for token in $tokens[3..]
        if test $skip_next -eq 1
            set skip_next 0
            continue
        end
        if contains -- "$token" status enqueue dequeue cancel watch history
            continue
        end
        if contains -- "$token" -i --interval
            set skip_next 1
            continue
        end
        if string match -q -- '-*' "$token"
            continue
        end
        if test "$command" = completion; and test "$token" = completion
            continue
        end
        return 1
    end

    return 0
end

function __fish_gh_mq_open_prs
    gh pr list --state open --limit 100 \
        --json number,title,headRefName \
        --jq '.[] | "\(.number)\t\(.title) [\(.headRefName)]"' \
        2>/dev/null
end

complete -c gh -n '__fish_gh_mq_at_command' -f \
    -a status -d 'Show current merge queue state'
complete -c gh -n '__fish_gh_mq_at_command' -f \
    -a enqueue -d 'Add a pull request to the merge queue'
complete -c gh -n '__fish_gh_mq_at_command' -f \
    -a dequeue -d 'Remove a pull request from the merge queue'
complete -c gh -n '__fish_gh_mq_at_command' -f \
    -a cancel -d 'Remove a pull request from the merge queue'
complete -c gh -n '__fish_gh_mq_at_command' -f \
    -a watch -d 'Watch until merged or removed from the queue'
complete -c gh -n '__fish_gh_mq_at_command' -f \
    -a history -d 'Show merge queue timeline events'
complete -c gh -n '__fish_gh_mq_at_command' -f \
    -a completion -d 'Print shell completion code'

complete -c gh -n '__fish_gh_mq_needs_selector' -f \
    -a '(__fish_gh_mq_open_prs)'

complete -c gh -n '__fish_gh_mq_is_active' -f \
    -s h -l help -d 'Show help'
complete -c gh -n 'test (__fish_gh_mq_command) = watch' -f \
    -s i -l interval -r -d 'Refresh interval in seconds' \
    -a '5 10 15 30 60'
complete -c gh -n '__fish_gh_mq_needs_interval' -f \
    -a '5 10 15 30 60'
complete -c gh -n 'test (__fish_gh_mq_command) = completion' -f \
    -a fish -d 'Fish shell completion'
