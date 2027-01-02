# pwsh -File scripts/lint-facts.ps1 <file>...
# Purpose: What PowerShell's own parser sees in the scripts, as JSON for lint-screens.py
# =============================================================================
# One unit per script without its shared blocks, and one per block of sync-codes.sh. Each has:
#   errors   syntax errors of the whole script
#   code     the source without its comments
#   calls    commands, [type]::Method(), throw, exit, and 'said', a text kept in @{ Say; Do; Text; Reason }: name, line, at, src, func, where, args, next, unused
#   where    what it stands in, outermost first: ['if', id, condition], ['case', id, key], ['loop', id, kind]
#   args     [parameter name or null, every text it can show, source]
#   funcs    functions: params, switches. counts: what ++ or += 1 raises, and where. tables: $x = @{ 'key' = 'text' }
# In a text <<$x>> is a value, <<$x=saved>> a value that is always a known text, <<,>> a list joined with commas.
# =============================================================================
using namespace System.Management.Automation.Language

$Switches = 'whole', 'nonewline', 'assecurestring', 'blank', 'stay', 'footer'

function Value($ast, $known) { '<<' + $ast.Extent.Text.Replace('<<', '').Replace('>>', '').Replace('=', '') + $(if ($null -ne $known) { "=$known" }) + '>>' }
function Comma($ast) { $ast -is [StringConstantExpressionAst] -and $ast.Value.Trim() -eq ',' }

# Every text an expression can be
function Texts($ast) {
    if ($ast -is [StringConstantExpressionAst]) { return $ast.Value }
    switch ($ast.GetType().Name) {
        'ExpandableStringExpressionAst' { return Expand $ast }
        'CommandExpressionAst' { return Texts $ast.Expression }
        'ParenExpressionAst' { return Texts $ast.Pipeline }
        'SubExpressionAst' { return Body $ast.SubExpression $ast }
        'ArrayExpressionAst' { return Body $ast.SubExpression $ast }
        'IfStatementAst' { return @(foreach ($c in $ast.Clauses) { Body $c.Item2 $ast }; if ($ast.ElseClause) { Body $ast.ElseClause $ast }) }
        'SwitchStatementAst' { return @(foreach ($c in $ast.Clauses) { Body $c.Item2 $ast }; if ($ast.Default) { Body $ast.Default $ast }) }
        'PipelineAst' {
            $one = $ast.PipelineElements[0]
            if ($ast.PipelineElements.Count -gt 1) { break }
            if ($one -is [CommandExpressionAst]) { return Texts $one }
            # A function that is one expression
            $f = $Funcs["$($one.GetCommandName())"]
            if ($f -and -not $Busy.Contains($f)) { [void]$Busy.Add($f); try { return Body $f.Body.EndBlock $ast } finally { [void]$Busy.Remove($f) } }
        }
        'VariableExpressionAst' {
            $known = Known $ast
            if ($known) { return $known }
        }
        'InvokeMemberExpressionAst' {
            if ("$($ast.Expression)" -match '^\[(System\.)?string\]$' -and "$($ast.Member)" -eq 'Join' -and (Comma $ast.Arguments[0])) { return '<<,>>' }
        }
        'BinaryExpressionAst' {
            $op = "$($ast.Operator)"
            if ($op -eq 'Plus') { return @(foreach ($a in Texts $ast.Left) { foreach ($b in Texts $ast.Right) { "$a$b" } }) | Select-Object -First 8 }
            if ($op -eq 'Join' -and (Comma $ast.Right)) { return '<<,>>' }
            if ($op -eq 'Multiply' -and $ast.Left -is [StringConstantExpressionAst] -and $ast.Right.Value -is [int]) { return $ast.Left.Value * $ast.Right.Value }
            if ($op -eq 'Format') {
                $with = @(if ($ast.Right -is [ArrayLiteralAst]) { $ast.Right.Elements } else { $ast.Right })
                return @(foreach ($t in Texts $ast.Left) {
                    [regex]::Replace($t, '\{(\d+)[^}]*\}', { param($m) $v = $with[[int]$m.Groups[1].Value]; if ($v) { Inside $v } else { '<<?>>' } })
                })
            }
        }
    }
    return Value $ast
}
# The texts of a { block } or function that is one expression
function Body($block, $ast) {
    if (@($block.Statements).Count -ne 1 -or $block.Statements[0] -isnot [StatementAst]) { return Value $ast }
    $s = $block.Statements[0]
    if ($s -is [ReturnStatementAst]) { $s = $s.Pipeline }
    if ($s) { Texts $s } else { Value $ast }
}
# A value as it stands inside a longer text: one mark for each text it can be. A cut text keeps its .Substring(...)
function Inside($ast) {
    @(foreach ($t in Texts $ast) { if ($t -eq '<<,>>' -or $t -match '^<<[^<]*\.Substring\([^<]*>>$') { $t } elseif ($t -match '<<') { Value $ast } else { Value $ast $t } }) | Select-Object -Unique -First 4
}
function Plain([string]$Text) { $Text.Replace('""', '"').Replace('`"', '"').Replace('`$', '$').Replace('`n', "`n").Replace('`r', "`r").Replace('`t', ' ') }
function Expand($ast) {
    $src = $ast.Extent.Text; $from = $ast.Extent.StartOffset
    $at = if ($src[0] -eq '@') { $src.IndexOf("`n") + 1 } else { 1 }
    $end = $src.Length - $(if ($src[0] -eq '@') { 3 } else { 1 })
    $out = @('')
    foreach ($n in $ast.NestedExpressions) {
        $text = Plain $src.Substring($at, $n.Extent.StartOffset - $from - $at)
        $out = @(foreach ($a in $out) { foreach ($b in Inside $n) { "$a$text$b" } }) | Select-Object -First 8
        $at = $n.Extent.EndOffset - $from
    }
    $rest = Plain $src.Substring($at, [Math]::Max(0, $end - $at))
    foreach ($a in $out) { "$a$rest" }
}
# The texts a variable is set to in this function, else at the top of the script
function Known($ast) {
    $name = "$($ast.VariablePath.UserPath)"; $f = (Place $ast).func
    $own = "$f|$name"
    $key = if ($Sets.ContainsKey($own)) { $own } else { "|$name" }
    if (-not $Sets[$key] -or $Busy.Contains($key)) { return }
    if (-not $Memo.ContainsKey($key)) {
        [void]$Busy.Add($key)
        $Memo[$key] = @(foreach ($v in $Sets[$key]) { Texts $v }) | Select-Object -Unique -First 6
        [void]$Busy.Remove($key)
    }
    $Memo[$key]
}
# The function a node stands in, and the ifs, cases and loops around it, outermost first
function Place($ast) {
    $known = $null
    if ($Places.TryGetValue($ast, [ref]$known)) { return $known }
    $p = $ast.Parent
    if (-not $p -or $p -is [FunctionDefinitionAst]) { return ($Places[$ast] = @{ func = "$($p.Name)"; where = @() }) }
    $up = Place $p; $in = $null; $id = $p.Extent.StartOffset
    if ($p -is [LoopStatementAst]) {
        if ($p -is [ForStatementAst] -or [object]::ReferenceEquals($ast, $p.Body)) { $in = 'loop', $id, $p.GetType().Name }
    } elseif ($ast -is [StatementBlockAst]) {
        $kind = if ($p -is [IfStatementAst]) { 'if' } elseif ($p -is [SwitchStatementAst]) { 'case' } else { return ($Places[$ast] = $up) }
        $in = 'else', $id, ''
        foreach ($k in $p.Clauses) { if ([object]::ReferenceEquals($k.Item2, $ast)) { $in = $kind, $id, $k.Item1.Extent.Text } }
    } elseif ($ast -is [ScriptBlockExpressionAst] -and $p -is [CommandAst] -and $p.GetCommandName() -in 'ForEach-Object', '%') { $in = 'loop', $id, 'pipe' }
    $Places[$ast] = if ($in) { @{ func = $up.func; where = @($up.where) + , $in } } else { $up }
    $Places[$ast]
}
# The loop right after the statement this call is
function Next-Loop($ast) {
    for ($c = $ast; $c.Parent -and $c.Parent -isnot [StatementBlockAst] -and $c.Parent -isnot [NamedBlockAst]; $c = $c.Parent) { }
    $all = $c.Parent.Statements; $i = $all.IndexOf($c)
    if ($i -lt 0 -or $i + 1 -ge $all.Count) { return }
    $n = $all[$i + 1]
    if ($n -is [ForEachStatementAst] -or $n -is [ForStatementAst]) { return $n.Extent.StartOffset }
    foreach ($e in @($n.PipelineElements)) { if ($e -is [CommandAst] -and $e.GetCommandName() -in 'ForEach-Object', '%') { return $e.Extent.StartOffset } }
}

# The commands and methods that lint-screens.py asks about, next to the functions of the script
$Watch = '^(Say|Say-.*|Log|Add-AgentFlag|Start-Elevated|Show-ReportResult|Write-.*|Read-.*|Switch-Shortcut|echo|Out-Host|Out-File|Set-Content|Add-Content|Get-Credential|pause|choice(\.exe)?|Split-Path|Stop-Process|Invoke-Step|Wait-WithSpinner|cmd(\.exe)?)$'
$WatchMethod = '^\[console\]::|^\$host\.ui\.write|^\[(io\.)?file\]::(write|append)all|\.(readkey|readline|promptforchoice|setshouldexit)$|^\[environment\]::exit$'

function Get-Unit([string]$File, [string]$Block, [string]$Src, [string]$Full) {
    $tokens = $null; $errors = $null
    $tree = [Parser]::ParseInput($Src, [ref]$tokens, [ref]$null)
    if ($Full) { [void][Parser]::ParseInput($Full, [ref]$null, [ref]$errors) }
    $code = New-Object Text.StringBuilder; $at = 0; $comment = [TokenKind]::Comment
    foreach ($t in $tokens) {
        if ($t.Kind -ne $comment) { continue }
        [void]$code.Append($Src, $at, $t.Extent.StartOffset - $at).Append("`n" * ($t.Extent.EndLineNumber - $t.Extent.StartLineNumber))
        $at = $t.Extent.EndOffset
    }
    [void]$code.Append($Src, $at, $Src.Length - $at)
    $Funcs = @{}; $Sets = @{}; $Memo = @{}; $Places = New-Object 'Collections.Generic.Dictionary[object,object]'; $Busy = New-Object Collections.Generic.HashSet[object]
    $info = @{}
    $by = @{}
    foreach ($k in 'FunctionDefinition', 'ForEachStatement', 'AssignmentStatement', 'Command', 'InvokeMemberExpression', 'ExitStatement', 'ThrowStatement', 'Hashtable',
        'FileRedirection', 'VariableExpression', 'UnaryExpression') { $by["${k}Ast"] = New-Object Collections.ArrayList }
    foreach ($n in $tree.FindAll({ $true }, $true)) { $list = $by[$n.GetType().Name]; if ($null -ne $list) { [void]$list.Add($n) } }

    foreach ($n in $by.FunctionDefinitionAst) {
        $Funcs[$n.Name] = $n
        $ps = @(if ($n.Parameters) { $n.Parameters } elseif ($n.Body.ParamBlock) { $n.Body.ParamBlock.Parameters })
        $names = @($ps | ForEach-Object { "$($_.Name.VariablePath.UserPath)".ToLower() })
        $info[$n.Name.ToLower()] = @{ params = $names; switches = @($ps | Where-Object { $_.StaticType -eq [switch] } | ForEach-Object { "$($_.Name.VariablePath.UserPath)".ToLower() }) }
        foreach ($p in $names) { $Sets["$($n.Name)|$p"] = $null }
    }
    foreach ($n in $by.ForEachStatementAst) { $Sets["$((Place $n).func)|$($n.Variable.VariablePath.UserPath)"] = $null }
    $tables = @(foreach ($n in $by.AssignmentStatementAst) {
        $left = if ($n.Left -is [ConvertExpressionAst]) { $n.Left.Child } else { $n.Left }
        if ($left -isnot [VariableExpressionAst] -or "$($n.Operator)" -ne 'Equals') { continue }
        $f = (Place $n).func; $key = "$f|$($left.VariablePath.UserPath)"
        if (-not $Sets.ContainsKey($key)) { $Sets[$key] = New-Object Collections.ArrayList }
        if ($null -ne $Sets[$key]) { [void]$Sets[$key].Add($n.Right) }
        $table = $n.Right.Expression
        if ($table -is [HashtableAst]) {
            @{ name = "$left".ToLower(); func = "$f".ToLower(); rows = @(foreach ($r in $table.KeyValuePairs) {
                if ($r.Item2 -is [PipelineAst] -and $r.Item2.Extent.Text -match "^['`"]") { , @("$($r.Item1.Value)", @(Texts $r.Item2)[0], $r.Item2.Extent.StartLineNumber) } }) }
        }
    })
    $calls = @(
        foreach ($n in $by.CommandAst) {
            $name = "$($n.GetCommandName())"; $own = $Funcs[$name]
            if (-not $own -and $name -notmatch $Watch) {
                if ($n.Extent.Text -match '-Confirm:?\s*\$true') { Fact $n '-confirm' @() }
                continue
            }
            $flags = $Switches + @(if ($own) { $info[$name.ToLower()].switches })
            $items = $n.CommandElements
            $with = @(for ($i = 1; $i -lt $items.Count; $i++) {
                $v = $items[$i]; $key = $null
                if ($v -is [CommandParameterAst]) {
                    $key = $v.ParameterName.ToLower(); $v = $v.Argument
                    if (-not $v -and $key -notin $flags -and $i + 1 -lt $items.Count -and $items[$i + 1] -isnot [CommandParameterAst]) { $i++; $v = $items[$i] }
                }
                , @($key, @(if ($v) { Texts $v }), "$v")
            })
            Fact $n $name $with
        }
        foreach ($n in $by.InvokeMemberExpressionAst) {
            $name = "$($n.Expression)$(if ($n.Static) { '::' } else { '.' })$($n.Member)" -replace '^\[System\.', '['
            if ($name -match $WatchMethod) { Fact $n $name @(foreach ($a in $n.Arguments) { , @($null, @(Texts $a), "$a") }) }
        }
        foreach ($n in $by.ExitStatementAst) { Fact $n 'exit' @() }
        foreach ($n in $by.ThrowStatementAst) { if ($n.Pipeline) { Fact $n 'throw' @(, @($null, @(Texts $n.Pipeline), "$($n.Pipeline)")) } }
        foreach ($n in $by.HashtableAst) { foreach ($r in $n.KeyValuePairs) { if ("$($r.Item1)" -in 'Say', 'Do', 'Text', 'Reason') { Fact $r.Item2 'said' @(, @($null, @(Texts $r.Item2), "$($r.Item2)")) } } }
        foreach ($n in $by.FileRedirectionAst) { Fact $n '>' @(, @($null, @(), "$($n.Location)")) }
        foreach ($n in $by.VariableExpressionAst) { if ($n.VariablePath.UserPath -match '.\?$') { Fact $n '$?' @() } }
    )
    $counts = @(foreach ($n in @($by.UnaryExpressionAst) + @($by.AssignmentStatementAst)) {
        $what = if ("$($n.TokenKind)" -match 'PlusPlus') { $n.Child } elseif ("$($n.Operator)" -eq 'PlusEquals' -and "$($n.Right)" -eq '1') { $n.Left } else { continue }
        , @("$what".ToLower(), @(foreach ($w in (Place $n).where) { if ($w[0] -eq 'loop') { $w[1] } }))
    })
    @{ file = $File; block = $Block; code = "$code"; calls = $calls; funcs = $info; tables = $tables; counts = $counts
       errors = @(foreach ($e in $errors) { , @($e.Extent.StartLineNumber, $e.Message) }) }
}
function Fact($ast, [string]$Name, $With) {
    # A key or value that is thrown away: [void]..., $null = ..., ... | Out-Null
    $up = $ast.Parent; $in = Place $ast
    $unused = $ast -is [InvokeMemberExpressionAst] -and ($up -is [ConvertExpressionAst] -and "$($up.Type)" -eq '[void]' -or "$($up.Parent.Parent)" -match '^\$null *=' -or "$($up.Parent)" -match '\| *Out-Null$')
    @{ name = $Name.ToLower(); args = $With; line = $ast.Extent.StartLineNumber; at = $ast.Extent.StartOffset; src = "$ast"
       func = $in.func.ToLower(); where = $in.where; next = $(if ($Name -match '^(Say|Log)') { Next-Loop $ast }); unused = $unused }
}

$blank = { param($m) $m.Value -replace '[^\n]' }
$units = foreach ($f in $args) {
    $src = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $f)).Replace("`r", '')
    if ($f -notlike '*.sh') {
        Get-Unit $f '' ([regex]::Replace($src, '(?ms)^# >>> (\w+)\n.*?^# <<< \1$', $blank)) $src
        continue
    }
    foreach ($m in [regex]::Matches($src, "(?ms)^BLOCK_(\w+)=\`$\(cat <<'BLOCK'\n(.*?)^BLOCK`$")) {
        $b = $m.Groups[2]
        Get-Unit $f $m.Groups[1].Value (($src.Substring(0, $b.Index) -replace '[^\n]') + $b.Value)
    }
}
ConvertTo-Json -InputObject @($units) -Depth 9 -Compress
