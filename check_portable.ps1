# Validate the syntax tree without evaluating any part of the imported script.
param([string]$ScriptPath)
$ErrorActionPreference = 'Stop'
$tokens = $null
$errors = $null
$tree = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$tokens, [ref]$errors)
if ($errors.Count -or $tree.ScriptRequirements -or $tree.UsingStatements.Count) {
    Write-Output '脚本语法、所需模块或运行环境不支持。'
    exit 1
}
$supported = @(
    'Join-Path','Split-Path','Resolve-Path','Test-Path','Get-Item','Get-ChildItem','New-Item',
    'Get-Content','Set-Content','Add-Content','Out-File','ConvertTo-Json','ConvertFrom-Json',
    'ConvertTo-Csv','ConvertFrom-Csv','Get-Date','Write-Output','Write-Host','Write-Error',
    'Write-Warning','Out-Null','Out-String','ForEach-Object','Where-Object','Select-Object',
    'Sort-Object','Measure-Object','Get-FileHash','Join-String','Write-Verbose'
)
foreach ($node in $tree.FindAll({$true}, $true)) {
    if ($node -is [System.Management.Automation.Language.CommandAst]) {
        $cmd = $node.GetCommandName()
        if ($node.InvocationOperator -ne 'Unknown' -or $cmd -notin $supported) {
            Write-Output "第 $($node.Extent.StartLineNumber) 行的命令需要移植。"
            exit 1
        }
    }
    if ($node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -or
        $node -is [System.Management.Automation.Language.TypeDefinitionAst] -or
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -or
        $node -is [System.Management.Automation.Language.RedirectionAst] -or
        ($node -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $node.VariablePath.UserPath -match '^env:' -and
            $node.VariablePath.UserPath -notmatch '^env:(APPDATA|LOCALAPPDATA|USERPROFILE|WINBRIDGE_CONFIG_DIR|WINBRIDGE_SHARED)$')) {
        Write-Output "第 $($node.Extent.StartLineNumber) 行依赖未支持的执行接口。"
        exit 1
    }
}
exit 0
