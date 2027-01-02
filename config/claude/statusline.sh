#!/usr/bin/env bash
# Claude Code sends one JSON object on stdin for each status update
exec jq -r '
    def directory:
        (.workspace.current_dir // .cwd // "")
        | if . == $ENV.HOME then "~"
          elif startswith($ENV.HOME + "/") then "~" + ltrimstr($ENV.HOME)
          else . end
        | split("/")
        | if length > 3 then ["…"] + .[-3:] else . end
        | join("/");

    def limits:
        [
            (.rate_limits.five_hour.used_percentage // empty | "5h \(floor)%"),
            (.rate_limits.seven_day.used_percentage // empty | "7d \(floor)%")
        ] | join(" · ");

    [
        ("󰚩 " + (.model.display_name // "?") +
            (if (.effort.level // "") != "" then " (\(.effort.level))" else "" end)),
        (directory | select(. != "") | " " + .),
        " \((.context_window.used_percentage // 0) | floor)%",
        (limits | select(. != "") | " " + .)
    ] | join(" │ ")
'
