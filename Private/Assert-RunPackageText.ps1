function Assert-RunPackageText {
    param([string] $What, [string] $Value, [int] $Limit, [switch] $Required, [switch] $SingleLine)
    if ([string]::IsNullOrWhiteSpace($Value)) {
        if ($Required) { throw "Export-RunPackage - $What is empty." }
        return
    }
    if ($Value.Length -gt $Limit) { throw "Export-RunPackage - $What has $($Value.Length) characters. The limit is $Limit." }
    if ($SingleLine -and $Value -match '[\x00-\x1F\x7F-\x9F]') { throw "Export-RunPackage - $What must be a single line of text." }
}
