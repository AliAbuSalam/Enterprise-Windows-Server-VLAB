$CsvPath = Join-Path $PSScriptRoot -ChildPath "add-users-to-groups.csv"

$UsersToGroupArray = @(Import-Csv -Path $CsvPath)

$Summary = @{
  Success = 0
  Failed = 0
  Skipped = 0
}
$ExistingGroups = [System.Collections.Generic.List[string]]::new()
$UsersToGroupArray | ForEach-Object -Process {
  $obj = @{
    SAMAccountName = $_.SAMAccountName.Trim()
    GroupsSAM = $_.GroupsSAM.Trim()
  }
  $Groups = @($obj.GroupsSAM -split ','| ForEach-Object { $_.Trim() } | Where-Object { $_ })
  $ListedGroups = [System.Collections.Generic.List[string]]::new()
  $Groups | ForEach-Object {
    if($ExistingGroups -contains $_){
      $ListedGroups.Add($_)
    } else {
      $Grp = Get-ADGroup -Filter "SAMAccountName -eq '$($_)'"
      if($null -ne $Grp){
        $ExistingGroups.Add($_)
        $ListedGroups.Add($_)
      } else {
        Write-Warning "Cannot find Group with SAMAccountName '$($_)'. Removed said Group."
      }
    }
  }

  if($ListedGroups.Count -eq 0){
    Write-Host "None of the group is valid. Skipping the user"
    $Summary.Skipped++
    return
  }

  $UserToAdd = Get-ADUser -Filter "SAMAccountName -eq '$($obj.SAMAccountName)'"
  if($null -eq $UserToAdd){
    Write-Warning "Cannot find User with SAMAccountName '$($obj.SAMAccountName)'. Skipped the user."
    $Summary.Skipped++
    return
  } else {
    try{
      Add-ADPrincipalGroupMembership -Identity $UserToAdd -MemberOf $ListedGroups -ErrorAction Stop
      $Summary.Success++
    } catch {
      Write-Error "Operation encountered an error. Reason: $($PSItem.Exception.Message). Current Param:"
      $obj | Format-Table | Out-Host
      $Summary.Failed++
    }
  }
}

Write-Host "Script has finished running. Summary:"
$Summary | Format-Table | Out-Host