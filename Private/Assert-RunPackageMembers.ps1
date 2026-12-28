function Assert-RunPackageMembers {
    param([string] $What, [object] $Item, [string[]] $Allowed)
    $Names = if ($Item -is [System.Collections.IDictionary]) { $Item.PSBase.Keys } else { $Item.PSObject.Properties.Name }
    foreach ($Name in $Names) {
        if ($Name -notin $Allowed) { throw "Export-RunPackage - $What has an unknown member '$Name'. Known members: $($Allowed -join ', ')." }
    }
}
