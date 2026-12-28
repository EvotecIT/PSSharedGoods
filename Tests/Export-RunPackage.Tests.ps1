Describe 'Export-RunPackage' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\PSSharedGoods.psd1" -Force

        function Read-PackageFile {
            param([string] $Package, [string] $Name)
            Get-Content -LiteralPath (Join-Path $Package $Name) -Raw -Encoding UTF8 | ConvertFrom-Json
        }
    }

    BeforeEach {
        $Folder = Join-Path $TestDrive ([guid]::NewGuid())
        $Started = [DateTime]::UtcNow.AddMinutes(-5)
        $Columns = @(
            @{ Key = 'name'; Label = 'Name'; Type = 'Text' }
            @{ Key = 'days'; Label = 'Days'; Type = 'Number' }
            @{ Key = 'enabled'; Label = 'Enabled'; Type = 'Boolean' }
            @{ Key = 'seen'; Label = 'Last seen'; Type = 'DateTime' }
        )
        $Run = @{ Path = $Folder; ProviderId = 'example-computers'; RunMode = 'PlanAndReport'; Started = $Started; Title = 'Example' }
    }

    It 'writes <Count> row(s) as a list and leaves out empty values' -ForEach @(
        @{ Count = 0 }
        @{ Count = 1 }
        # More than one block of rows is written.
        @{ Count = 2001 }
    ) {
        $Seen = [DateTime]::new(2026, 7, 1, 12, 30, 0, [DateTimeKind]::Local)
        $Rows = @(for ($Number = 1; $Number -le $Count; $Number++) { @{ name = "Zażółć $Number"; days = $Number; enabled = $false; seen = $Seen } })
        if ($Count) { $Rows[-1] = [PSCustomObject] @{ name = @('last', '', 'row'); days = $null; enabled = $null; seen = $null } }

        $Result = Export-RunPackage @Run -Dataset @{ Key = 'computers'; Title = 'Computers'; ObjectKind = 'computer'; Columns = $Columns; Rows = $Rows }

        $Json = [System.IO.File]::ReadAllText((Join-Path $Result.Path 'data/computers.json'))
        $Json | Should -Match '^\{"schemaVersion":2,"rows":\[.*\]\}$'
        $Read = @(($Json | ConvertFrom-Json).rows)
        $Read | Should -HaveCount $Count
        if ($Count -gt 1) {
            $Read[0].name | Should -BeExactly 'Zażółć 1'
            $Json | Should -Match ([regex]::Escape($Seen.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", [cultureinfo]::InvariantCulture)))
        }
        if ($Count) {
            $Read[-1].name | Should -Be 'last; row'
            $Read[-1].PSObject.Properties.Name | Should -Be 'name'
        }
        $Manifest = Read-PackageFile $Result.Path 'package.json'
        $Manifest.datasets[0].rowCount | Should -Be $Count
        $Manifest.datasets[0].objectKind | Should -Be 'computer'
    }

    It 'lists every file with its size and hash, and leaves no staging folder' {
        $Report = Join-Path $TestDrive 'report.html'
        Set-Content -LiteralPath $Report -Value '<html></html>'

        $Result = Export-RunPackage @Run -ReportPath $Report -Dataset @{ Key = 'computers'; Title = 'Computers'; Columns = $Columns; Rows = @() }

        Split-Path $Result.Path -Leaf | Should -Be "example-computers-$($Result.RunId)"
        @(Get-ChildItem -LiteralPath $Folder -Force) | Should -HaveCount 1
        $Manifest = Read-PackageFile $Result.Path 'package.json'
        $Manifest.files.path | Should -Be @('findings.json', 'data/computers.json', 'report/index.html')
        foreach ($File in $Manifest.files) {
            $Item = Get-Item -LiteralPath (Join-Path $Result.Path $File.path)
            $Item.Length | Should -Be $File.size
            (Get-FileHash -LiteralPath $Item.FullName -Algorithm SHA256).Hash | Should -Be $File.sha256
        }
        $Result.SizeBytes | Should -Be (Get-ChildItem -LiteralPath $Result.Path -Recurse -File | Measure-Object -Property Length -Sum).Sum
        [System.IO.File]::ReadAllText((Join-Path $Result.Path 'package.sha256')) | Should -Be (Get-FileHash -LiteralPath (Join-Path $Result.Path 'package.json') -Algorithm SHA256).Hash
    }

    It 'writes figures, findings, gaps and earlier runs' {
        $Guid = [guid]::NewGuid()
        $Earlier = $Started.AddDays(-7)
        $Result = Export-RunPackage @Run -Gap 'Domain emea.contoso.com could not be read.' -Figure @{ Key = 'to-disable'; Label = 'To disable'; Kind = 'Count'; Value = 2 } -Finding @{
            Id = 'stale'; Severity = 'Medium'; Title = 'Stale computers'; Objects = @{ Name = 'PC1'; Kind = 'computer'; ObjectGuid = $Guid; Domain = 'contoso.com' }
        } -History @(
            @{ Ended = $Earlier; Values = @{ 'to-disable' = 5 } }
            @{ Ended = $Earlier.AddDays(-7); Values = @{ 'to-disable' = 9 } }
        )

        $Findings = Read-PackageFile $Result.Path 'findings.json'
        $Findings.figures[0].value | Should -Be 2
        $Findings.findings[0].objectCount | Should -Be 1
        $Findings.findings[0].objects[0].objectGuid | Should -Be $Guid.ToString('D')
        $Findings.gaps[0] | Should -Match 'emea.contoso.com'
        # Oldest first, whatever the order they were given in.
        $Findings.history.values.'to-disable' | Should -Be @(9, 5)
    }

    It 'accepts keys named like properties of a dictionary' {
        $Result = Export-RunPackage @Run -Figure @{ Key = 'count'; Label = 'Count'; Kind = 'Count'; Value = 1 }, @{ Key = 'keys'; Label = 'Keys'; Kind = 'Count'; Value = 1 } -History @{
            Ended = $Started.AddDays(-7); Values = @{ count = 0; keys = 3 }
        }

        $Point = @((Read-PackageFile $Result.Path 'findings.json').history)[0]
        $Point.values.count | Should -Be 0
        $Point.values.keys | Should -Be 3
    }

    It 'writes filters and tones, also when a filter column has many values' {
        $Result = Export-RunPackage @Run -Dataset @{
            Key = 'actions'; Title = 'Actions'; Filters = 'result', 'enabled'
            Columns = @{ Key = 'result'; Label = 'Result'; Type = 'Text'; Tones = [ordered] @{ Failed = 'Danger'; Completed = 'Success' } }, @{ Key = 'enabled'; Label = 'Enabled'; Type = 'Boolean' }
            Rows = @(1..30 | ForEach-Object { @{ result = "Result $_"; enabled = $true } })
        }

        $Table = (Read-PackageFile $Result.Path 'package.json').datasets[0]
        $Table.filters | Should -Be @('result', 'enabled')
        $Table.columns[0].tones.Failed | Should -BeExactly 'Danger'
        $Table.columns[0].tones.Completed | Should -BeExactly 'Success'
        $Table.columns[1].PSObject.Properties.Name | Should -Not -Contain 'tones'
    }

    It 'lists the first 10,000 objects of a finding and counts all of them' {
        $Objects = for ($Number = 1; $Number -le 10001; $Number++) { @{ Name = "PC$Number"; Kind = 'computer' } }

        $Result = Export-RunPackage @Run -Finding @{ Id = 'stale'; Severity = 'Low'; Title = 'Stale'; Objects = $Objects }

        $Finding = (Read-PackageFile $Result.Path 'findings.json').findings[0]
        $Finding.objectCount | Should -Be 10001
        @($Finding.objects) | Should -HaveCount 10000
    }

    It 'refuses <Case> and leaves nothing behind' -ForEach @(
        @{ Case = 'a value that looks like a password hash'; Message = '*32-character hexadecimal value*name*'; Extra = @{ Dataset = @{ Key = 'computers'; Title = 'Computers'; Columns = @{ Key = 'name'; Label = 'Name'; Type = 'Text' }; Rows = @{ name = "it's '0123456789abcdef0123456789ABCDEF" } } } }
        @{ Case = 'a hash in a finding'; Message = '*findings.json*32-character*'; Extra = @{ Verdict = '0123456789abcdef0123456789abcdef' } }
        @{ Case = 'a member that is not a column'; Message = "*'secret'*not a column*"; Extra = @{ Dataset = @{ Key = 'computers'; Title = 'Computers'; Columns = @{ Key = 'name'; Label = 'Name'; Type = 'Text' }; Rows = @{ name = 'PC1'; secret = 'x' } } } }
        @{ Case = 'a text in a number column'; Message = '*is a Number*'; Extra = @{ Dataset = @{ Key = 'computers'; Title = 'Computers'; Columns = @{ Key = 'days'; Label = 'Days'; Type = 'Number' }; Rows = @{ days = 'N/A' } } } }
        @{ Case = 'a text that is too long'; Message = '*4001 characters*'; Extra = @{ Dataset = @{ Key = 'computers'; Title = 'Computers'; Columns = @{ Key = 'name'; Label = 'Name'; Type = 'Text' }; Rows = @{ name = 'x' * 4001 } } } }
        @{ Case = 'columns that differ only in case'; Message = '*listed twice*'; Extra = @{ Dataset = @{ Key = 'computers'; Title = 'Computers'; Columns = @{ Key = 'lastLogon'; Label = 'Last logon'; Type = 'Text' }, @{ Key = 'lastlogon'; Label = 'Last logon'; Type = 'Text' } } } }
        @{ Case = 'a filter that is not a column'; Message = "*filter 'state'*not a column*"; Extra = @{ Dataset = @{ Key = 'computers'; Title = 'Computers'; Filters = 'state'; Columns = @{ Key = 'name'; Label = 'Name'; Type = 'Text' } } } }
        @{ Case = 'a filter on a number'; Message = '*Only Text and Boolean*'; Extra = @{ Dataset = @{ Key = 'computers'; Title = 'Computers'; Filters = 'days'; Columns = @{ Key = 'days'; Label = 'Days'; Type = 'Number' } } } }
        @{ Case = 'an unknown tone'; Message = "*tone 'Red'*"; Extra = @{ Dataset = @{ Key = 'computers'; Title = 'Computers'; Columns = @{ Key = 'name'; Label = 'Name'; Type = 'Text'; Tones = @{ PC1 = 'Red' } } } } }
        @{ Case = 'tones on a number'; Message = '*only a Text column*'; Extra = @{ Dataset = @{ Key = 'computers'; Title = 'Computers'; Columns = @{ Key = 'days'; Label = 'Days'; Type = 'Number'; Tones = @{ '1' = 'Info' } } } } }
        @{ Case = 'a package above the size limit'; Message = '*limit*1 MB*'; Extra = @{ MaximumSizeMB = 1; Dataset = @{ Key = 'computers'; Title = 'Computers'; Columns = @{ Key = 'name'; Label = 'Name'; Type = 'Text' }; Rows = @(1..400 | ForEach-Object { @{ name = 'x' * 3000 } }) } } }
        @{ Case = 'an earlier run with an unknown figure'; Message = "*'moved'*not a figure*"; Extra = @{ History = @{ Ended = [DateTime]::UtcNow.AddDays(-9); Values = @{ moved = 1 } } } }
        @{ Case = 'an earlier run that is not earlier'; Message = '*not before this run*'; Extra = @{ History = @{ Ended = [DateTime]::UtcNow; Values = @{} } } }
        @{ Case = 'a failed run without a reason'; Message = '*StateReason is empty*'; Extra = @{ State = 'Failed' } }
        @{ Case = 'figures of a failed run'; Message = '*Only a completed run*'; Extra = @{ State = 'Failed'; StateReason = 'Stopped.'; Figure = @{ Key = 'failed'; Label = 'Failed'; Kind = 'Count'; Value = 1 } } }
    ) {
        { Export-RunPackage @Run @Extra } | Should -Throw $Message

        @(Get-ChildItem -LiteralPath $Folder -Force -ErrorAction SilentlyContinue) | Should -HaveCount 0
    }

    It 'never replaces an existing package' {
        $RunId = [guid]::NewGuid()
        $First = Export-RunPackage @Run -RunId $RunId -Verdict 'First'

        { Export-RunPackage @Run -RunId $RunId -Verdict 'Second' } | Should -Throw '*already exists*'

        (Read-PackageFile $First.Path 'findings.json').verdict | Should -Be 'First'
        @(Get-ChildItem -LiteralPath $Folder -Force) | Should -HaveCount 1
    }

    It 'also describes a run that was only a preview' {
        $WhatIfPreference = $true
        $Result = Export-RunPackage @Run -State 'Failed' -StateReason 'The directory could not be reached.'
        $WhatIfPreference = $false

        (Read-PackageFile $Result.Path 'package.json').stateReason | Should -Be 'The directory could not be reached.'
    }
}
