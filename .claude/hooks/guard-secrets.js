#!/usr/bin/env node
// PreToolUse hook: blocks tool calls that would read the plugin's saved
// settings, which hold the Home Assistant URL and access token. That covers
// the settings file itself (settings/ha_dashboard.lua) and the KOReader HTTP
// Inspector paths that print the plugin's settings or client.
//
// A guard against accidents, not a sandbox: Claude Code passes the tool call
// as JSON on stdin; exit code 2 blocks it and shows stderr to Claude.

const BLOCKED = [
    /ui\/ha_dashboard\/(settings|client)\b/i,   // inspector: plugin settings/client
    /settings\/ha_dashboard\.lua\b/i,           // the settings file
];

let input = "";
process.stdin.on("data", (chunk) => (input += chunk));
process.stdin.on("end", () => {
    let call;
    try {
        call = JSON.parse(input);
    } catch {
        process.exit(0); // not ours to judge
    }
    const ti = call.tool_input || {};
    const text = [ti.command, ti.file_path, ti.path, ti.glob, ti.url]
        .filter((v) => typeof v === "string")
        .join("\n")
        .replace(/\\/g, "/");

    const hit = BLOCKED.find((re) => re.test(text));
    if (hit) {
        process.stderr.write(
            "Blocked: this would read the HA dashboard plugin's saved settings, " +
            "which contain the Home Assistant token. Check only specific non-secret " +
            "fields (e.g. the tile count) another way, or ask the user.\n"
        );
        process.exit(2);
    }
    process.exit(0);
});
