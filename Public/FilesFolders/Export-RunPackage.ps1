function Export-RunPackage {
    <#
    .SYNOPSIS
    Writes the data of a finished run as a run package that another product can import.

    .DESCRIPTION
    Writes one folder named <ProviderId>-<RunId> with package.json, package.sha256, findings.json, one data\<key>.json
    for each dataset and, when ReportPath is given, report\index.html. The format is run package version 2.

    The package is written to a .partial- folder first and renamed when it is complete, so a reader never sees half
    of it. An existing package is never replaced. Everything is checked before the rename: a value beyond a limit of
    the format, an undeclared column or a bare 32-character hexadecimal value, which looks like a password hash,
    stops the export with an error and leaves nothing behind.

    The function always writes, also when the caller runs with -WhatIf, because it only describes what the run did.

    .PARAMETER Path
    Folder that holds the packages. It is created when it does not exist.

    .PARAMETER ProviderId
    ID of the product and of what the run was about, in lower-case letters, digits and hyphens, such as
    'cleanupmonster-computers'. An importer follows the newest package of one ID, so runs about different things need
    different IDs.

    .PARAMETER ProductVersion
    Version of the product that ran.

    .PARAMETER RunId
    ID of the run. A new one is created by default.

    .PARAMETER State
    Completed, Rejected (the product refused its own result) or Failed. Default is Completed.

    .PARAMETER StateReason
    Why the run was rejected or failed. Required for these two states.

    .PARAMETER RunMode
    Applied when the run was allowed to make changes or send email to its real recipients, otherwise PlanAndReport.

    .PARAMETER Page
    How the run is presented: a dictionary with Title (up to 60 characters), Summary (up to 200 characters), Icon and Group.

    .PARAMETER Started
    When the run started.

    .PARAMETER Ended
    When the run ended. Default is now.

    .PARAMETER Actor
    Account that ran it. Default is the current account.

    .PARAMETER ComputerName
    Computer that ran it. Default is the current computer.

    .PARAMETER Title
    What ran, such as 'Computer cleanup'.

    .PARAMETER Verdict
    The result in a sentence.

    .PARAMETER Scope
    Domains the run covered.

    .PARAMETER Figure
    The main numbers, the most important four first. Each has Key, Label, Kind (Count, Percent or Age) and Value.
    Only a completed run has figures.

    .PARAMETER Gap
    What the run could not read, one sentence each.

    .PARAMETER Finding
    The problems found. Each has Id, Severity (Low, Medium, High or Critical), Title and optionally Detail, Fix, Area,
    ObjectCount and Objects. Each object has Name, Kind and optionally ObjectGuid, Domain and Reason. When a finding has
    more than 10,000 objects, the first 10,000 are listed and ObjectCount keeps the full number.
    Only a completed run has findings.

    .PARAMETER History
    Earlier runs, so trends can start before the first import. Each has Ended and Values, a dictionary of figure keys and
    numbers. The keys must be figures of this run. Points are written oldest first, and only the newest 400 are kept.

    .PARAMETER Dataset
    The tables, and the first one opens. Each has Key, Title, Columns, Rows and optionally:
    - Description
    - ObjectKind: 'user', 'computer' or 'group', when each row is that kind of Active Directory object
    - Filters: up to 12 keys of Text or Boolean columns to offer as one-click filters, most useful first. A Text column
      gives one filter for each of its 8 most common values, so choose columns with a few different values.
    Each column has Key, Label and Type (Text, Number, Boolean or DateTime), and their order is the display order. A Text
    column can have Tones, a dictionary with up to 20 exact values and how each one reads: Success, Warning, Danger or Info.
    Rows are dictionaries or objects whose members are column keys. Members without a value are left out. DateTime values
    are written in UTC, and a list in a Text column is joined with '; '. Rows show in the order given.

    .PARAMETER ReportPath
    A finished HTML report that needs no other file. It is copied to the package. Optional.

    .PARAMETER MaximumSizeMB
    Largest package to write. Default is 100, which is also what an importer accepts by default.

    .EXAMPLE
    $exportRunPackageSplat = @{
        Path       = 'C:\RunPackages\Example'
        ProviderId = 'example'
        RunMode    = 'PlanAndReport'
        Started    = (Get-Date).AddMinutes(-5)
        Title      = 'Computer cleanup'
        Scope      = 'contoso.com'
        Figure     = @{ Key = 'to-disable'; Label = 'To disable'; Kind = 'Count'; Value = 1 }
        Dataset    = @{
            Key     = 'computers'
            Title   = 'Computers'
            Columns = @(
                @{ Key = 'name'; Label = 'Name'; Type = 'Text' }
                @{ Key = 'lastLogon'; Label = 'Last logon'; Type = 'DateTime' }
            )
            Rows    = @(
                @{ name = 'PC-001'; lastLogon = (Get-Date).AddDays(-200) }
            )
        }
    }
    Export-RunPackage @exportRunPackageSplat

    Writes a package with one figure and one table, and returns its path, run ID, size and number of rows.

    .NOTES
    A failure is a terminating error. Callers that must not stop use try and catch.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $Path,
        [Parameter(Mandatory)][string] $ProviderId,
        [string] $ProductVersion,
        [guid] $RunId = [guid]::NewGuid(),
        [ValidateSet('Completed', 'Rejected', 'Failed')][string] $State = 'Completed',
        [string] $StateReason,
        [Parameter(Mandatory)][ValidateSet('PlanAndReport', 'Applied')][string] $RunMode,
        [System.Collections.IDictionary] $Page,
        [Parameter(Mandatory)][DateTime] $Started,
        [DateTime] $Ended = [DateTime]::UtcNow,
        [string] $Actor = $(if ([Environment]::UserDomainName) { "$([Environment]::UserDomainName)\$([Environment]::UserName)" } else { [Environment]::UserName }),
        [string] $ComputerName = [Environment]::MachineName,
        [Parameter(Mandatory)][string] $Title,
        [string] $Verdict,
        [AllowNull()][AllowEmptyCollection()][string[]] $Scope,
        [AllowNull()][AllowEmptyCollection()][object[]] $Figure,
        [AllowNull()][AllowEmptyCollection()][string[]] $Gap,
        [AllowNull()][AllowEmptyCollection()][object[]] $Finding,
        [AllowNull()][AllowEmptyCollection()][object[]] $History,
        [AllowNull()][AllowEmptyCollection()][object[]] $Dataset,
        [string] $ReportPath,
        [ValidateRange(1, 1048576)][int] $MaximumSizeMB = 100
    )

    $ErrorActionPreference = 'Stop'
    $Invariant = [System.Globalization.CultureInfo]::InvariantCulture
    $Utf8 = [System.Text.UTF8Encoding]::new($false)
    # JSON may write the character before a value as \u0027, \b or \f, whose letters and digits would hide a hash.
    $BareHash = [regex]::new('(?:(?<![0-9A-Fa-f])|\\u[0-9A-Fa-f]{4}|\\[bf])[0-9A-Fa-f]{32}(?![0-9A-Fa-f])', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
    $BareHashText = 'a 32-character hexadecimal value, which can be a password hash. Write a GUID with hyphens, and never export a hash'

    # The helpers are script blocks, so the function stays complete when a build copies it into another module.
    $CheckText = {
        param([string] $What, [string] $Value, [int] $Limit, [switch] $Required, [switch] $SingleLine)
        if ([string]::IsNullOrWhiteSpace($Value)) {
            if ($Required) { throw "Export-RunPackage - $What is empty." }
            return
        }
        if ($Value.Length -gt $Limit) { throw "Export-RunPackage - $What has $($Value.Length) characters. The limit is $Limit." }
        if ($SingleLine -and $Value -match '[\x00-\x1F\x7F-\x9F]') { throw "Export-RunPackage - $What must be a single line of text." }
    }
    $CheckMembers = {
        param([string] $What, [object] $Item, [string[]] $Allowed)
        $Names = if ($Item -is [System.Collections.IDictionary]) { $Item.PSBase.Keys } else { $Item.PSObject.Properties.Name }
        foreach ($Name in $Names) {
            if ($Name -notin $Allowed) { throw "Export-RunPackage - $What has an unknown member '$Name'. Known members: $($Allowed -join ', ')." }
        }
    }
    $CheckCount = {
        param([string] $What, [long] $Count, [long] $Limit)
        if ($Count -gt $Limit) { throw "Export-RunPackage - $What has $Count entries. The limit is $Limit." }
    }
    $ToUtc = {
        param([DateTime] $Value)
        $Value.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", $Invariant)
    }
    $WriteJson = {
        param([string] $FileName, [object] $Content)
        $Json = ConvertTo-Json -InputObject $Content -Depth 8 -Compress
        if ($BareHash.IsMatch($Json)) { throw "Export-RunPackage - $FileName would contain $BareHashText." }
        [System.IO.File]::WriteAllText([System.IO.Path]::Combine($Staging, $FileName), $Json, $Utf8)
    }
    $GetSha256 = {
        param([string] $FilePath)
        $Algorithm = [System.Security.Cryptography.SHA256]::Create()
        $Stream = [System.IO.File]::OpenRead($FilePath)
        try {
            [System.BitConverter]::ToString($Algorithm.ComputeHash($Stream)).Replace('-', '').ToLowerInvariant()
        } finally {
            $Stream.Dispose()
            $Algorithm.Dispose()
        }
    }

    if ($ProviderId -cnotmatch '\A[a-z0-9][a-z0-9-]{0,63}\z') { throw "Export-RunPackage - ProviderId '$ProviderId' may contain only lower-case letters, digits and hyphens." }
    if ($State -ne 'Completed') {
        & $CheckText 'StateReason' $StateReason 4000 -Required
        if ($Figure.Count -or $Finding.Count) { throw "Export-RunPackage - Only a completed run can have figures and findings. The state is $State." }
    }
    & $CheckText 'StateReason' $StateReason 4000
    & $CheckText 'ProductVersion' $ProductVersion 512
    & $CheckText 'Actor' $Actor 512
    & $CheckText 'ComputerName' $ComputerName 512
    & $CheckText 'Title' $Title 512 -Required
    & $CheckText 'Verdict' $Verdict 4000
    if ($Ended.ToUniversalTime() -lt $Started.ToUniversalTime()) { throw 'Export-RunPackage - The run ends before it starts.' }
    if ($Ended.ToUniversalTime() -gt [DateTime]::UtcNow.AddMinutes(10)) { throw 'Export-RunPackage - The run ends in the future.' }

    $Manifest = [ordered] @{ format = 'evotec.run-package'; schemaVersion = 2; providerId = $ProviderId }
    if ($ProductVersion) { $Manifest['productVersion'] = $ProductVersion }
    $Manifest['runId'] = $RunId.ToString('D')
    $Manifest['state'] = $State
    if ($StateReason) { $Manifest['stateReason'] = $StateReason }
    $Manifest['runMode'] = $RunMode
    if ($Page) {
        & $CheckMembers 'Page' $Page 'Title', 'Summary', 'Icon', 'Group'
        & $CheckText 'Page title' $Page['Title'] 60 -Required -SingleLine
        & $CheckText 'Page summary' $Page['Summary'] 200 -Required -SingleLine
        $Icons = 'shield', 'key', 'user', 'users', 'computer', 'server', 'domain', 'policy', 'update', 'certificate', 'events', 'password', 'cleanup', 'report'
        $Groups = 'Security', 'Directory', 'Directory hygiene', 'Infrastructure', 'Monitoring and events', 'Other'
        if ($Page['Icon'] -cnotin $Icons) { throw "Export-RunPackage - Page icon '$($Page['Icon'])' is not known. Use one of: $($Icons -join ', ')." }
        if ($Page['Group'] -cnotin $Groups) { throw "Export-RunPackage - Page group '$($Page['Group'])' is not known. Use one of: $($Groups -join ', ')." }
        $Manifest['page'] = [ordered] @{ title = [string] $Page['Title']; summary = [string] $Page['Summary']; icon = [string] $Page['Icon']; group = [string] $Page['Group'] }
    }
    $Manifest['startedUtc'] = & $ToUtc $Started
    $Manifest['endedUtc'] = & $ToUtc $Ended
    if ($Actor) { $Manifest['actor'] = $Actor }
    if ($ComputerName) { $Manifest['host'] = $ComputerName }
    $Manifest['findings'] = 'findings.json'

    # findings.json
    $Scopes = [string[]] @($Scope | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $Gaps = [string[]] @($Gap | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    & $CheckCount 'Scope' $Scopes.Count 1000
    & $CheckCount 'Gap' $Gaps.Count 1000
    & $CheckCount 'Figure' $Figure.Count 50
    & $CheckCount 'Finding' $Finding.Count 500
    foreach ($Value in $Scopes) { & $CheckText 'A scope' $Value 512 }
    foreach ($Value in $Gaps) { & $CheckText 'A gap' $Value 4000 }

    $UsedKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $FitsKind = {
        param([string] $Kind, [decimal] $Number)
        if ($Kind -ceq 'Percent') { $Number -ge 0 -and $Number -le 100 } else { $Number -ge 0 -and $Number -le 100000000000 -and $Number -eq [decimal]::Truncate($Number) }
    }
    $Figures = [System.Collections.Generic.List[object]]::new()
    $FigureKinds = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
    foreach ($Item in $Figure) {
        & $CheckMembers 'A figure' $Item 'Key', 'Label', 'Kind', 'Value'
        $Key = [string] $Item.Key
        if ($Key -cnotmatch '\A[a-z0-9]+(-[a-z0-9]+)*\z' -or $Key.Length -gt 64) { throw "Export-RunPackage - Figure key '$Key' must have up to 64 lower-case letters, digits and single hyphens." }
        if (-not $UsedKeys.Add($Key)) { throw "Export-RunPackage - Figure '$Key' is listed twice." }
        & $CheckText "The label of figure '$Key'" $Item.Label 512 -Required -SingleLine
        if ($Item.Kind -cnotin 'Count', 'Percent', 'Age') { throw "Export-RunPackage - Figure '$Key' must be a Count, Percent or Age." }
        if ($null -eq $Item.Value) { throw "Export-RunPackage - Figure '$Key' has no value. Leave out a figure that is not known." }
        $Number = [decimal] $Item.Value
        if (-not (& $FitsKind $Item.Kind $Number)) { throw "Export-RunPackage - Figure '$Key' has the value $Number, which does not fit $($Item.Kind)." }
        $Figures.Add([ordered] @{ key = $Key; label = [string] $Item.Label; kind = [string] $Item.Kind; value = $(if ($Item.Kind -ceq 'Percent') { $Number } else { [long] $Number }) })
        $FigureKinds[$Key] = [string] $Item.Kind
    }

    $Points = [System.Collections.Generic.List[object]]::new()
    foreach ($Item in $History) {
        & $CheckMembers 'A history point' $Item 'Ended', 'Values'
        if ($Item.Ended -isnot [DateTime]) { throw 'Export-RunPackage - A history point has no Ended date.' }
        if ($Item.Ended.ToUniversalTime() -ge $Started.ToUniversalTime()) { throw "Export-RunPackage - The history point $(& $ToUtc $Item.Ended) is not before this run." }
        $Values = [ordered] @{}
        # PSBase, because a key named count or keys would hide the property of the dictionary.
        foreach ($Key in $Item.Values.PSBase.Keys) {
            if ($null -eq $Item.Values[$Key]) { continue }
            if (-not $FigureKinds.ContainsKey($Key)) { throw "Export-RunPackage - A history point has the value '$Key', which is not a figure of this run." }
            $Number = [decimal] $Item.Values[$Key]
            if (-not (& $FitsKind $FigureKinds[$Key] $Number)) { throw "Export-RunPackage - A history point has the value $Number for figure '$Key', which does not fit $($FigureKinds[$Key])." }
            $Values[$Key] = if ($FigureKinds[$Key] -ceq 'Percent') { $Number } else { [long] $Number }
        }
        if ($Values.PSBase.Count) { $Points.Add([ordered] @{ endedUtc = & $ToUtc $Item.Ended; values = $Values }) }
    }
    $Points = @($Points | Sort-Object -Property { $_['endedUtc'] } | Select-Object -Last 400)

    $UsedKeys.Clear()
    $ListedObjects = 0
    $Findings = [System.Collections.Generic.List[object]]::new()
    foreach ($Item in $Finding) {
        & $CheckMembers 'A finding' $Item 'Id', 'Severity', 'Title', 'Detail', 'Fix', 'Area', 'ObjectCount', 'Objects'
        $Id = [string] $Item.Id
        if ($Id -cnotmatch '\A[a-z0-9][a-z0-9.-]{0,127}\z') { throw "Export-RunPackage - Finding ID '$Id' must have up to 128 lower-case letters, digits, dots and hyphens." }
        if (-not $UsedKeys.Add($Id)) { throw "Export-RunPackage - Finding '$Id' is listed twice." }
        if ($Item.Severity -cnotin 'Low', 'Medium', 'High', 'Critical') { throw "Export-RunPackage - Finding '$Id' must have the severity Low, Medium, High or Critical." }
        & $CheckText "The title of finding '$Id'" $Item.Title 512 -Required
        & $CheckText "The detail of finding '$Id'" $Item.Detail 4000
        & $CheckText "The fix of finding '$Id'" $Item.Fix 4000
        & $CheckText "The area of finding '$Id'" $Item.Area 512
        $Objects = [System.Collections.Generic.List[object]]::new()
        $ObjectCount = 0
        foreach ($Object in $Item.Objects) {
            if ($null -eq $Object) { continue }
            $ObjectCount++
            if ($ObjectCount -gt 10000) { continue }
            & $CheckMembers "An object of finding '$Id'" $Object 'Name', 'Kind', 'ObjectGuid', 'Domain', 'Reason'
            & $CheckText "The name of an object of finding '$Id'" $Object.Name 512 -Required
            & $CheckText "The kind of an object of finding '$Id'" $Object.Kind 512 -Required
            & $CheckText "The domain of an object of finding '$Id'" $Object.Domain 512
            & $CheckText "The reason of an object of finding '$Id'" $Object.Reason 4000
            $Entry = [ordered] @{ name = [string] $Object.Name; kind = [string] $Object.Kind }
            if ($Object.ObjectGuid) { $Entry['objectGuid'] = ([guid] $Object.ObjectGuid).ToString('D') }
            if ($Object.Domain) { $Entry['domain'] = [string] $Object.Domain }
            if ($Object.Reason) { $Entry['reason'] = [string] $Object.Reason }
            $Objects.Add($Entry)
        }
        if ($null -ne $Item.ObjectCount) {
            if ([int] $Item.ObjectCount -lt $ObjectCount) { throw "Export-RunPackage - Finding '$Id' lists more objects than it counts." }
            $ObjectCount = [int] $Item.ObjectCount
        }
        $ListedObjects += $Objects.Count
        $Entry = [ordered] @{ id = $Id; severity = [string] $Item.Severity; title = [string] $Item.Title }
        if ($Item.Detail) { $Entry['detail'] = [string] $Item.Detail }
        if ($Item.Fix) { $Entry['fix'] = [string] $Item.Fix }
        if ($Item.Area) { $Entry['area'] = [string] $Item.Area }
        $Entry['objectCount'] = $ObjectCount
        $Entry['objects'] = $Objects.ToArray()
        $Findings.Add($Entry)
    }
    & $CheckCount 'The list of objects in all findings' $ListedObjects 100000

    $FindingsContent = [ordered] @{ schemaVersion = 2; title = $Title }
    if ($Verdict) { $FindingsContent['verdict'] = $Verdict }
    $FindingsContent['scopes'] = $Scopes
    $FindingsContent['figures'] = $Figures.ToArray()
    $FindingsContent['gaps'] = $Gaps
    $FindingsContent['findings'] = $Findings.ToArray()
    if ($Points.Count) { $FindingsContent['history'] = $Points }

    & $CheckCount 'Dataset' $Dataset.Count 20

    $Root = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($Path)
    $Package = [System.IO.Path]::Combine($Root, "$ProviderId-$($RunId.ToString('D'))")
    if (Test-Path -LiteralPath $Package) { throw "Export-RunPackage - A package for this run already exists: $Package" }
    $Staging = [System.IO.Path]::Combine($Root, ".partial-$([guid]::NewGuid().ToString('D'))")
    $MaximumBytes = [long] $MaximumSizeMB * 1MB

    # .NET calls write also when the caller runs with -WhatIf.
    try {
        $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::Combine($Staging, 'data'))
        $FileNames = [System.Collections.Generic.List[string]]::new()
        & $WriteJson 'findings.json' $FindingsContent
        if ([System.IO.FileInfo]::new([System.IO.Path]::Combine($Staging, 'findings.json')).Length -gt 32MB) { throw 'Export-RunPackage - findings.json is larger than 32 MB.' }
        $FileNames.Add('findings.json')

        $UsedKeys.Clear()
        $TotalRows = 0
        $Datasets = [System.Collections.Generic.List[object]]::new()
        foreach ($Table in $Dataset) {
            & $CheckMembers 'A dataset' $Table 'Key', 'Title', 'Description', 'ObjectKind', 'Filters', 'Columns', 'Rows'
            $Key = [string] $Table.Key
            if ($Key -cnotmatch '\A[a-z0-9]+(-[a-z0-9]+)*\z' -or $Key.Length -gt 64) { throw "Export-RunPackage - Dataset key '$Key' must have up to 64 lower-case letters, digits and single hyphens." }
            if (-not $UsedKeys.Add($Key)) { throw "Export-RunPackage - Dataset '$Key' is listed twice." }
            & $CheckText "The title of dataset '$Key'" $Table.Title 512 -Required
            & $CheckText "The description of dataset '$Key'" $Table.Description 4000
            if ($Table.ObjectKind -and $Table.ObjectKind -cnotin 'user', 'computer', 'group') { throw "Export-RunPackage - The object kind of dataset '$Key' must be user, computer or group." }

            $Types = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
            $Columns = [System.Collections.Generic.List[object]]::new()
            foreach ($Column in $Table.Columns) {
                & $CheckMembers "A column of dataset '$Key'" $Column 'Key', 'Label', 'Type', 'Tones'
                $Name = [string] $Column.Key
                if ($Name -cnotmatch '\A[a-z][A-Za-z0-9]{0,63}\z') { throw "Export-RunPackage - Column key '$Name' of dataset '$Key' must be camelCase with up to 64 letters and digits." }
                # Keys that differ only in case would overwrite each other in a row.
                if ($Name -in $Types.PSBase.Keys) { throw "Export-RunPackage - Column '$Name' of dataset '$Key' is listed twice." }
                & $CheckText "The label of column '$Name' of dataset '$Key'" $Column.Label 512 -Required
                if ($Column.Type -cnotin 'Text', 'Number', 'Boolean', 'DateTime') { throw "Export-RunPackage - Column '$Name' of dataset '$Key' must be Text, Number, Boolean or DateTime." }
                $Types[$Name] = [string] $Column.Type
                $ColumnEntry = [ordered] @{ key = $Name; label = [string] $Column.Label; type = [string] $Column.Type }
                if ($Column.Tones) {
                    if ($Column.Type -cne 'Text') { throw "Export-RunPackage - Column '$Name' of dataset '$Key' has tones, but only a Text column can have them." }
                    if ($Column.Tones -isnot [System.Collections.IDictionary]) { throw "Export-RunPackage - The tones of column '$Name' of dataset '$Key' must be a dictionary of values and tones." }
                    & $CheckCount "The tones of column '$Name' of dataset '$Key'" $Column.Tones.PSBase.Count 20
                    # Values are exact, so Failed and failed can both have a tone.
                    $Tones = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::Ordinal)
                    foreach ($Tone in $Column.Tones.GetEnumerator()) {
                        & $CheckText "A value with a tone in column '$Name' of dataset '$Key'" ([string] $Tone.Key) 4000 -Required
                        if ($Tone.Value -cnotin 'Success', 'Warning', 'Danger', 'Info') { throw "Export-RunPackage - The tone '$($Tone.Value)' in column '$Name' of dataset '$Key' must be Success, Warning, Danger or Info." }
                        $Tones.Add([string] $Tone.Key, [string] $Tone.Value)
                    }
                    if ($Tones.PSBase.Count) { $ColumnEntry['tones'] = $Tones }
                }
                $Columns.Add($ColumnEntry)
            }
            if ($Columns.Count -eq 0) { throw "Export-RunPackage - Dataset '$Key' has no columns." }
            & $CheckCount "The columns of dataset '$Key'" $Columns.Count 60
            $Filters = [System.Collections.Generic.List[string]]::new()
            foreach ($Filter in $Table.Filters) {
                if ([string]::IsNullOrEmpty($Filter)) { continue }
                $Type = $null
                if (-not $Types.TryGetValue([string] $Filter, [ref] $Type)) { throw "Export-RunPackage - Dataset '$Key' has the filter '$Filter', which is not a column." }
                if ($Type -cnotin 'Text', 'Boolean') { throw "Export-RunPackage - Dataset '$Key' has the filter '$Filter', which is a $Type column. Only Text and Boolean columns can be filters." }
                if ($Filters.Contains([string] $Filter)) { throw "Export-RunPackage - Dataset '$Key' has the filter '$Filter' twice." }
                $Filters.Add([string] $Filter)
            }
            & $CheckCount "The filters of dataset '$Key'" $Filters.Count 12

            $FileName = "data/$Key.json"
            $RowCount = 0
            $Chunk = [System.Collections.Generic.List[object]]::new(1000)
            $Writer = [System.IO.StreamWriter]::new([System.IO.Path]::Combine($Staging, 'data', "$Key.json"), $false, $Utf8)
            try {
                $WriteChunk = {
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
                $Writer.Write('{"schemaVersion":2,"rows":[')
                foreach ($Row in $Table.Rows) {
                    if ($null -eq $Row) { continue }
                    $RowCount++
                    if ($RowCount -gt 250000) { throw "Export-RunPackage - Dataset '$Key' has more than 250000 rows." }
                    $Values = [ordered] @{}
                    $IsDictionary = $Row -is [System.Collections.IDictionary]
                    foreach ($Member in $(if ($IsDictionary) { $Row.GetEnumerator() } else { $Row.PSObject.Properties })) {
                        $Name = if ($IsDictionary) { [string] $Member.Key } else { $Member.Name }
                        $Value = $Member.Value
                        $Type = $null
                        if (-not $Types.TryGetValue($Name, [ref] $Type)) { throw "Export-RunPackage - A row of dataset '$Key' has the member '$Name', which is not a column." }
                        if ($null -eq $Value) { continue }
                        switch ($Type) {
                            'Text' {
                                if ($Value -isnot [string] -and $Value -is [System.Collections.IEnumerable]) {
                                    $Value = @($Value | Where-Object { -not [string]::IsNullOrWhiteSpace([string] $_) }) -join '; '
                                }
                                $Value = [string] $Value
                                if ([string]::IsNullOrWhiteSpace($Value)) { continue }
                                if ($Value.Length -gt 4000) { throw "Export-RunPackage - A value of column '$Name' of dataset '$Key' has $($Value.Length) characters. The limit is 4000." }
                                $Values[$Name] = $Value
                            }
                            'Number' {
                                if ($Value -is [int] -or $Value -is [long] -or $Value -is [int16] -or $Value -is [byte] -or $Value -is [uint32] -or $Value -is [uint16] -or $Value -is [sbyte]) {
                                    $Values[$Name] = [long] $Value
                                } elseif ($Value -is [decimal] -or $Value -is [uint64]) {
                                    $Values[$Name] = [decimal] $Value
                                } elseif (($Value -is [double] -or $Value -is [single]) -and -not [double]::IsNaN($Value) -and -not [double]::IsInfinity($Value)) {
                                    $Values[$Name] = [double] $Value
                                } else {
                                    throw "Export-RunPackage - Column '$Name' of dataset '$Key' is a Number, but a row has a $($Value.GetType().Name)."
                                }
                            }
                            'Boolean' {
                                if ($Value -isnot [bool]) { throw "Export-RunPackage - Column '$Name' of dataset '$Key' is a Boolean, but a row has a $($Value.GetType().Name)." }
                                $Values[$Name] = [bool] $Value
                            }
                            'DateTime' {
                                if ($Value -is [DateTimeOffset]) {
                                    $Value = $Value.UtcDateTime
                                } elseif ($Value -isnot [DateTime]) {
                                    throw "Export-RunPackage - Column '$Name' of dataset '$Key' is a DateTime, but a row has a $($Value.GetType().Name)."
                                }
                                $Values[$Name] = $Value.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", $Invariant)
                            }
                        }
                    }
                    $Chunk.Add($Values)
                    if ($Chunk.Count -ge 1000) { . $WriteChunk }
                }
                if ($Chunk.Count -gt 0) { . $WriteChunk }
                $Writer.Write(']}')
            } finally {
                $Writer.Dispose()
            }
            $TotalRows += $RowCount
            if ($TotalRows -gt 500000) { throw 'Export-RunPackage - The datasets have more than 500000 rows in total.' }
            $Entry = [ordered] @{ key = $Key; title = [string] $Table.Title }
            if ($Table.Description) { $Entry['description'] = [string] $Table.Description }
            if ($Table.ObjectKind) { $Entry['objectKind'] = [string] $Table.ObjectKind }
            if ($Filters.Count) { $Entry['filters'] = $Filters.ToArray() }
            $Entry['file'] = $FileName
            $Entry['rowCount'] = $RowCount
            $Entry['columns'] = $Columns.ToArray()
            $Datasets.Add($Entry)
            $FileNames.Add($FileName)
        }
        if ($Datasets.Count -eq 0) { [System.IO.Directory]::Delete([System.IO.Path]::Combine($Staging, 'data')) }

        if ($ReportPath) {
            $ReportSource = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($ReportPath)
            $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::Combine($Staging, 'report'))
            $ReportTarget = [System.IO.Path]::Combine($Staging, 'report', 'index.html')
            [System.IO.File]::Copy($ReportSource, $ReportTarget)
            if ([regex]::IsMatch([System.IO.File]::ReadAllText($ReportTarget), '(?<![0-9A-Fa-f])[0-9A-Fa-f]{32}(?![0-9A-Fa-f])')) { throw "Export-RunPackage - The report contains $BareHashText." }
            $Manifest['report'] = [ordered] @{ folder = 'report'; entry = 'index.html' }
            $FileNames.Add('report/index.html')
        }

        $TotalBytes = [long] 0
        $Files = [System.Collections.Generic.List[object]]::new()
        foreach ($FileName in $FileNames) {
            $FilePath = [System.IO.Path]::Combine($Staging, $FileName.Replace('/', [string] [System.IO.Path]::DirectorySeparatorChar))
            $Size = [System.IO.FileInfo]::new($FilePath).Length
            $TotalBytes += $Size
            $Files.Add([ordered] @{ path = $FileName; size = $Size; sha256 = (& $GetSha256 $FilePath) })
        }
        $Manifest['datasets'] = $Datasets.ToArray()
        $Manifest['files'] = $Files.ToArray()
        & $WriteJson 'package.json' $Manifest
        $ManifestPath = [System.IO.Path]::Combine($Staging, 'package.json')
        $HashPath = [System.IO.Path]::Combine($Staging, 'package.sha256')
        [System.IO.File]::WriteAllText($HashPath, (& $GetSha256 $ManifestPath), $Utf8)
        $TotalBytes += [System.IO.FileInfo]::new($ManifestPath).Length + [System.IO.FileInfo]::new($HashPath).Length
        if ($TotalBytes -gt $MaximumBytes) { throw "Export-RunPackage - The package has $([Math]::Ceiling($TotalBytes / 1MB)) MB. The limit is $MaximumSizeMB MB." }

        # A virus scanner can hold a new file for a moment, which blocks the rename of its folder.
        for ($Attempt = 1; ; $Attempt++) {
            try {
                [System.IO.Directory]::Move($Staging, $Package)
                break
            } catch {
                if ($Attempt -ge 10 -or [System.IO.Directory]::Exists($Package)) { throw }
                Start-Sleep -Milliseconds 300
            }
        }
    } catch {
        $Failure = $_
        try {
            if ([System.IO.Directory]::Exists($Staging)) { [System.IO.Directory]::Delete($Staging, $true) }
        } catch {
            Write-Warning "Export-RunPackage - The incomplete folder $Staging could not be removed. $($_.Exception.Message)"
        }
        throw $Failure
    }

    [PSCustomObject] @{
        Path         = $Package
        RunId        = $RunId
        State        = $State
        DatasetCount = $Datasets.Count
        RowCount     = $TotalRows
        SizeBytes    = $TotalBytes
    }
}
