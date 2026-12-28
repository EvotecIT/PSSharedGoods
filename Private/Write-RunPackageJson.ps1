function Write-RunPackageJson {
    param(
        [string] $FileName,
        [object] $Content,
        [string] $Staging,
        [regex] $BareHash,
        [string] $BareHashText,
        [System.Text.Encoding] $Utf8
    )
    $Json = ConvertTo-Json -InputObject $Content -Depth 8 -Compress
    if ($BareHash.IsMatch($Json)) { throw "Export-RunPackage - $FileName would contain $BareHashText." }
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($Staging, $FileName), $Json, $Utf8)
}
