function Write-RunPackageChunk {
    param(
        [System.Collections.Generic.List[object]] $Chunk,
        [System.IO.StreamWriter] $Writer,
        [int] $RowCount,
        [string] $Key,
        [regex] $BareHash,
        [string] $BareHashText,
        [long] $MaximumBytes,
        [int] $MaximumSizeMB
    )
    $Json = ConvertTo-Json -InputObject $Chunk.ToArray() -Depth 2 -Compress
    if ($BareHash.IsMatch($Json)) {
        $Names = foreach ($Checked in $Chunk) {
            foreach ($CheckedName in $Checked.PSBase.Keys) { if ($BareHash.IsMatch([string] $Checked[$CheckedName])) { $CheckedName } }
        }
        throw "Export-RunPackage - Dataset '$Key' contains $BareHashText. Columns: $(($Names | Select-Object -Unique) -join ', ')."
    }
    if ($RowCount -gt $Chunk.Count) { $Writer.Write(',') }
    $Writer.Write($Json.Substring(1, $Json.Length - 2))
    $Chunk.Clear()
    if ($Writer.BaseStream.Length -gt $MaximumBytes) { throw "Export-RunPackage - Dataset '$Key' alone is larger than the limit of $MaximumSizeMB MB." }
}
