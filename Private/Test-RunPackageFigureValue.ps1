function Test-RunPackageFigureValue {
    param([string] $Kind, [decimal] $Number)
    if ($Kind -ceq 'Percent') { $Number -ge 0 -and $Number -le 100 } else { $Number -ge 0 -and $Number -le 100000000000 -and $Number -eq [decimal]::Truncate($Number) }
}
