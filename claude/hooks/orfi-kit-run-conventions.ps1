# Adapter: runs a shared orfi-kit Claude hook script for Copilot CLI or Codex.
# Normalizes the platform's tool payload to Claude's shape (tool_input.file_path),
# runs ~/.claude/hooks/orfi-kit-<HookName>.sh in Git Bash, and wraps plain-text
# output as the platform's additionalContext JSON. JSON output passes through.
# Advisory: always exits 0 and never blocks a tool call.
param(
    [Parameter(Mandatory = $true)][string]$HookName,
    [Parameter(Mandatory = $true)][ValidateSet('copilot', 'codex')][string]$Platform
)

$ErrorActionPreference = 'SilentlyContinue'
$raw = [Console]::In.ReadToEnd()
if ([string]::IsNullOrWhiteSpace($raw)) { exit 0 }
try { $payload = $raw | ConvertFrom-Json } catch { exit 0 }

function Get-Prop($obj, [string[]]$names) {
    foreach ($n in $names) { if ($obj -and $obj.PSObject.Properties[$n]) { return $obj.$n } }
    return $null
}

# Resolve the target file path from any of the known payload shapes.
$file = $null
$input1 = Get-Prop $payload @('tool_input')
$file = Get-Prop $input1 @('file_path', 'path', 'filePath')
if (-not $file) {
    $args1 = Get-Prop $payload @('toolArgs', 'tool_args')
    if ($args1 -is [string]) { try { $args1 = $args1 | ConvertFrom-Json } catch { $args1 = $null } }
    $file = Get-Prop $args1 @('path', 'file_path', 'filePath')
}
if (-not $file) {
    # Codex apply_patch: take the first file named in the patch text.
    $patch = Get-Prop $input1 @('command', 'patch', 'input')
    if ($patch -is [array]) { $patch = $patch -join "`n" }
    if ($patch -match '\*\*\* (?:Update|Add) File:\s*(\S+)') { $file = $Matches[1] }
}
$exts = @{ 'load-csharp-conventions' = '\.cs$'; 'load-cpp-conventions' = '\.(cpp|hpp|h|hh|hxx|cc|cxx|inl)$' }
$extPattern = if ($exts.ContainsKey($HookName)) { $exts[$HookName] } else { '\.cs$' }
if (-not $file -or $file -notmatch $extPattern) { exit 0 }
if (-not [IO.Path]::IsPathRooted($file)) {
    $cwd = Get-Prop $payload @('cwd')
    if ($cwd) { $file = Join-Path $cwd $file }
}
$file = $file -replace '\\', '/'

$bash = 'C:\Program Files\Git\bin\bash.exe'
if (-not (Test-Path $bash)) { exit 0 }
$script = "$($env:USERPROFILE -replace '\\', '/')/.claude/hooks/orfi-kit-$HookName.sh"

$claudePayload = @{ tool_name = 'Edit'; tool_input = @{ file_path = $file } } | ConvertTo-Json -Compress
$env:ORFI_HOOK_PLATFORM = $Platform
$out = ($claudePayload | & $bash $script 2>$null) -join "`n"

if ($HookName -eq 'load-csharp-conventions') {
    $xmlRules = @'
[ORFI C# XML DOCS - write them now, in this edit (/orfi-kit-xml-docs)]
- Every public, protected and static member you add or touch gets a /// block. Private: never. Internal: optional.
- Methods: <summary>, <param> per parameter, <returns> if non-void, <exception> if it throws.
  Constructors: <summary> + <param>. Classes/records/interfaces/properties/events: <summary>. Enums: <summary> on the enum and every member.
- Formal third-person present tense ("Resolves...", "Gets..."). No I/we/you, no narrative, ticket or changelog notes.
- Skip tests, *.g.cs, *.designer.cs, Migrations. Never suppress CS1591.
'@
    $out = if ([string]::IsNullOrWhiteSpace($out)) { $xmlRules } elseif ($out.TrimStart().StartsWith('{')) { $out } else { "$out`n`n$xmlRules" }
}
if ($HookName -eq 'load-cpp-conventions' -and $file -match '\.(h|hpp|hh|hxx)$') {
    $doxRules = @'
[ORFI C++ DOXYGEN - write them now, in this header edit (/orfi-kit-doxygen-docs)]
- Every public, protected and static member, and every namespace-scope class, struct, enum, template and free function you add or touch in a header gets a Doxygen block (/** */ or ///). Private: never. .cpp files: not required.
- Functions: @brief, @param per parameter, @return if non-void, @throws if it throws. Types: @brief. Enums: @brief on the enum and every enumerator.
- Formal third-person present tense. No I/we/you, no narrative, ticket or changelog notes.
'@
    $out = if ([string]::IsNullOrWhiteSpace($out)) { $doxRules } elseif ($out.TrimStart().StartsWith('{')) { $out } else { "$out`n`n$doxRules" }
}
if ([string]::IsNullOrWhiteSpace($out)) { exit 0 }

if ($out.TrimStart().StartsWith('{')) { $out; exit 0 }

if ($Platform -eq 'copilot') {
    @{ additionalContext = $out } | ConvertTo-Json -Compress
} else {
    @{ hookSpecificOutput = @{ hookEventName = 'PreToolUse'; additionalContext = $out } } | ConvertTo-Json -Compress -Depth 3
}
exit 0
