Import-Module .\PSSharedGoods.psd1 -Force

$Started = Get-Date
$Services = Get-Service | Select-Object -First 20

$exportRunPackageSplat = @{
    Path       = "$PSScriptRoot\Output\RunPackages"
    # The ID names the product and what the run was about. An importer follows the newest package of one ID.
    ProviderId = 'example-services'
    RunMode    = 'PlanAndReport'
    Started    = $Started
    Title      = 'Service inventory'
    Verdict    = "$(@($Services).Count) services were read."
    Page       = @{ Title = 'Services'; Summary = 'Services of this computer.'; Icon = 'server'; Group = 'Infrastructure' }
    Figure     = @{ Key = 'stopped'; Label = 'Stopped services'; Kind = 'Count'; Value = @($Services | Where-Object Status -EQ 'Stopped').Count }
    Dataset    = @{
        Key         = 'services'
        Title       = 'Services'
        Description = 'The first 20 services.'
        Columns     = @(
            @{ Key = 'name'; Label = 'Service'; Type = 'Text' }
            @{ Key = 'running'; Label = 'Running'; Type = 'Boolean' }
            @{ Key = 'dependencies'; Label = 'Depends on'; Type = 'Text' }
        )
        Rows        = foreach ($Service in $Services) {
            @{
                name         = $Service.Name
                running      = $Service.Status -eq 'Running'
                # Several values are joined with '; '.
                dependencies = $Service.ServicesDependedOn.Name
            }
        }
    }
}
Export-RunPackage @exportRunPackageSplat
