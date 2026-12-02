param(
  [securestring]$DefaultPassword,
  [switch]$UseDefaultPasswordFromConfig = $false,
  [switch]$SkipDefaultPassword = $false
)
$ConfigFilePath = Join-Path -Path $PSscriptRoot -ChildPath "add-bulk-groups-and-users-config.json"
$ConfigFile = Get-Content -Path $ConfigFilePath | ConvertFrom-Json

$GroupsObjectArray = @(Import-Csv -Path $ConfigFile.groupsCSV)
$UsersObjectArray = @(Import-Csv -Path $ConfigFile.usersCSV)

$GroupsCount = $GroupsObjectArray.Count
$UsersCount = $UsersObjectArray.Count

function AssignDefaultPassword {
  param(
    [SecureString]$DefaultPass,
    [String]$PassFromConfig,
    [Int]$MinPassLength = 7
  )
  if($MinPassLength -lt 7){
    $MinPassLength = 7
  }

  # Define the source of default password
  $DefaultPasswordFromConfigFileExist = -not [string]::IsNullOrWhiteSpace($PassFromConfig)
  if($DefaultPass.Length -gt 0){ 
    if($DefaultPass.Length -ge $MinPassLength){
      Write-Host "Found Default password from parameter. set Default Password from parameter" -ForegroundColor "green"
      return $DefaultPass
    } else {
      Write-Warning "Default Password sent by parameter is too short. Cannot be used."
    }
  }

  if($DefaultPasswordFromConfigFileExist) {
    if($PassFromConfig.Length -ge $MinPassLength){
      Write-Host "Default Password found on config file. Set Default Password from config file." -ForegroundColor "green"
      return ConvertTo-SecureString -String $PassFromConfig -AsPlainText -Force
    } else {
      Write-Warning "Default Password found on config file is too short. It cannot be used."
    }
  }

  Write-Warning "Default Password for Users creation is not found."
  $IsCredentialValid = $false
  While(-not $IsCredentialValid){
    $PassObj = PasswordPrompt -MinimumLength $MinPassLength
    $TempId1 = [PSCredential]::New('temp', $PassObj.PassInput)
    $TempId2 = [PSCredential]::New('temp2', $PassObj.PassCOnfirm)
    if($TempId1.GetNetworkCredential().Password -ceq $TempId2.GetNetworkCredential().Password){
      $IsCredentialValid = $true
      return ConvertTo-SecureString -String $TempId1.GetNetworkCredential().Password -AsPlainText -Force
    } else {
      Write-Warning "The password you put in the first and second time is not the same. Please re-enter password."
    }
  }
}
function CheckPasswordValidity {
  param(
    [Parameter(Mandatory)]
    [securestring]$Password,
    [int]$MinimumLength
  )
  if($null -eq $password){
    return $false
  }
  if($password.Length -lt $MinimumLength){
    return $false
  }
  return $true
}

function PasswordPrompt {
  Param(
    [int]$MinimumLength
  )
  $DefaultPassInput = Read-Host "Please enter default password: " -AsSecureString
  $IsPasswordValid = CheckPasswordValidity -Password $DefaultPassInput -MinimumLength $MinimumLength
  while(-not $IsPasswordValid){
    Write-Warning "Password cannot be empty and need a minimum length of $MinimumLength."
    $DefaultPassInput = Read-Host "Enter Password: " -AsSecureString
    if($null -ne $DefaultPassInput){
      $IsPasswordValid = CheckPasswordValidity -Password $DefaultPassInput -MinimumLength $MinimumLength
    }
  }
  $DefaultPassConfirmation = Read-Host "Confirm your password: " -AsSecureString
  return @{
    PassInput = $DefaultPassInput
    PassConfirm = $DefaultPassConfirmation
  }
}

if($UsersCount -gt 0){
  if($SkipDefaultPassword){
    Write-Warning "Default password is skipped. Make sure every users have password set up."
  } else {
    $PassFromConfig = $null
    if($UseDefaultPasswordFromConfig -and $ConfigFile.DefaultPassword -is [string]){
      $PassFromConfig = $ConfigFile.DefaultPassword
    }
    [int]$MinLength = 0
    [int]::TryParse($ConfigFile.MinimumPasswordLength, [ref]$MinLength)
    $DefaultPass = AssignDefaultPassword -DefaultPass $DefaultPassword -PassFromConfig $PassFromConfig -MinPassLength $MinLength
  }
}

# Create Groups from $GroupsArray
$Summary = @{
  Groups = @{
    Created = 0
    Skipped = 0
    Failed = 0
  }
  Users = @{
    Created = 0
    Skipped = 0
    Failed = 0
  }
}

function ConvertObjectsToHashTables {  # convert Array of objects to Array of Hashtables
  param(
    [PSObject[]]$ArrayOfObjects
  )
  return @(
    $ArrayOfObjects | ForEach-Object {
      $currentHash = @{}
      foreach($property in $_.PSObject.Properties){
        $currentHash[$property.name] = $property.value
      }
      $currentHash
    }
  )
}

function ParseToBool {
  param(
    [string]$StringToParse
  )
  $TempVar = $false
  [boolean]::TryParse($StringToParse.ToLower().Trim(), [ref]$TempVar) | Out-Null
  return $TempVar
}

if($GroupsCount -gt 0){
  $GroupsArray = ConvertObjectsToHashTables($GroupsObjectArray)
  
  $GroupsArray | ForEach-Object {
    $params = $_
  
    # Returns an error if name or path parameter is empty.
    if([string]::IsNullOrWhiteSpace($params.Name) -or [string]::IsNullOrWhiteSpace($params.Path)){
      Write-Error "Creation of group failed. Name or Path cannot be empty!"
      $Summary.Groups.Failed++
      return
    }
    $existingGroup = Get-ADGroup -Filter "Name -eq '$($params.Name)'" -SearchBase "$($params.Path)" -SearchScope OneLevel
  
    # Skip the group creation if group with the same name and path already exist.
    if(-not [string]::IsNullOrWhiteSpace($existingGroup)){ 
      Write-Host "Skipped creation of Group $($params.Name). Already exist."
      $Summary.Groups.Skipped++
    } else {
      # Create the group
      try {
        New-ADGroup @params
      } catch {
        Write-Error "Creation of group with parameter below has failed. Reasons: $PSItem"
        $params | Format-Table -AutoSize | Out-String | Write-Host -ForegroundColor "Yellow" 
        $Summary.Groups.Failed++
        return
      }
      Write-Host "index: $index"
      $Summary.Groups.Created++
    }
  }
} else {
  Write-Host "No Groups or Groups CSV detected. Skipping Groups Creation"
}

if($UsersCount -gt 0){
  $UsersArray = ConvertObjectsToHashTables($UsersObjectArray) 
  $UsersArray | ForEach-Object {
    $params = $_

    $IsUserExist = Get-ADUser -Filter "SAMAccountName -eq '$($params.SAMAccountName)'" `
      -SearchBase "$($params.Path)" -SearchScope 1
    if($null -ne $IsUserExist){
      Write-Host "User with SAMAccountName:$($params.SAMAccountName) already exist on path:$($params.Path)"
      Write-Host "Skip creation of user"
      $Summary.Users.Skipped++
      return
    }
    $params["Name"] = "$($_.GivenName) $($_.Surname)"
    $params["DisplayName"] = $params["Name"]
    $params["UserPrincipalName"] = "$($params.SAMAccountName)@$($ConfigFile.domain)"    
    $params["Enabled"] = ParseToBool -StringToParse $($params.Enabled)
    $params["ChangePasswordAtLogon"] = ParseToBool -StringToParse $($params.ChangePasswordAtLogon)

    $HasWorkingPassword = -not [string]::IsNullOrWhiteSpace($params.AccountPassword)
    if(-not $HasWorkingPassword -and -not $SkipDefaultPassword){
      Write-Warning "User $($params.Name) password is not detected. Using default password."
      $params["AccountPassword"] = $DefaultPass
    } elseif(-not $HasWorkingPassword -and $SkipDefaultPassword -and $params.Enabled){
      Write-Warning "User has no working password and cannot be 'Enabled'. Skip creating user."
      $Summary.Users.Skipped++
      return
    } else {
      $params["AccountPassword"] = ConvertTo-SecureString -String $($params.AccountPassword) -AsPlainText -Force
    }
    
    try {
      New-ADUser @params
      $Summary.Users.Created++
    } catch {
      Write-Error "Creation of user with parameter below has failed. Reasons: $PSItem"
      $params | Format-Table -AutoSize | Out-String | Write-Host -ForegroundColor "Yellow" 
      $Summary.Users.Failed++
      try{ #Removing any failed user creation
        Write-Host "Cleaning failed user creation..."
        $BrokenUser = Get-ADUser -filter "SAMAccountName -eq '$($params.SamAccountName)'" `
          -SearchBase "$($params.Path)" -SearchScope 1 
        if($null -ne $BrokenUser){
          Set-ADObject $BrokenUser -ProtectedFromAccidentalDeletion:$false
          Remove-ADUser -Identity $BrokenUser -Confirm:$false
          Write-Host "Successfully cleaned failed user creation."
        } else {
          Write-Host "Cannot find the failed user in domain."
        }
      } catch {
        Write-Error "Something wrong with the failed user creation. Reasons: $PSItem"
      }
    }
  }
}

Write-Host "The script finished running."
Write-Host "Summary of groups:"
$Summary.Groups | Format-Table | Out-Host
Write-Host "Summary of users:"
$Summary.Users | Format-Table | Out-Host