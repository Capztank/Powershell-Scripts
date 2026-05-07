# Load UI assembly
Add-Type -AssemblyName Microsoft.VisualBasic

# 1. UI Prompts for Environment and Setup
$envName = [Microsoft.VisualBasic.Interaction]::InputBox("Enter Azure Environment (AzureCloud, AzureUSGovernment):", "0. Environment", "AzureCloud")
$subscriptionName = [Microsoft.VisualBasic.Interaction]::InputBox("Enter Subscription Name:", "1. Subscription", "Production")
$reason = [Microsoft.VisualBasic.Interaction]::InputBox("Enter Justification:", "2. PIM Reason", "Cloud Engineering Task")
$hours = [Microsoft.VisualBasic.Interaction]::InputBox("Enter Duration in Hours:", "3. Duration", "1")

if ([string]::IsNullOrWhiteSpace($envName) -or [string]::IsNullOrWhiteSpace($subscriptionName)) { return }
$isoDuration = "PT$($hours)H"

# 2. Connect to the specified Azure Environment
# Set the Az context first
Set-AzEnvironment -Name $envName | Out-Null
Connect-AzAccount -Environment $envName

# Set the Graph context (Commercial uses 'Global', GCC High uses 'USGov')
$graphEnv = if ($envName -eq "AzureUSGovernment") { "USGov" } else { "Global" }
Connect-MgGraph -Environment $graphEnv -Scopes "RoleManagement.ReadWrite.Directory", "PrivilegedAccess.ReadWrite.AzureResources"

# 3. Get Subscription Info
$sub = Get-AzSubscription -SubscriptionName $subscriptionName -ErrorAction SilentlyContinue
if (-not $sub) { 
    Write-Error "Subscription '$subscriptionName' not found in $envName."
    return 
}
$resourceId = "/subscriptions/$($sub.Id)"

# 4. Standard Role Definitions
$standardRoles = @{
    "Owner"       = "8e3af657-a8ff-443c-a75c-2fe8c4bcb635"
    "Contributor" = "b24988ac-6180-42a0-ab88-20f7382dd24c"
    "Reader"      = "acdd72a7-3385-48ef-bd42-f606fba81ae7"
}

# 5. Fetch and Filter Eligible Assignments
Write-Host "Checking eligibility in $envName..." -ForegroundColor Cyan
$myEligible = Get-MgEntraPrivilegedAccessAzureResourceRoleAssignment -Filter "ResourceId eq '$resourceId'" | 
              Where-Object { $_.AssignmentState -eq "Eligible" }

$choices = $myEligible | Where-Object { 
    $_.RoleDefinitionId -in $standardRoles.Values 
} | Select-Object @{Name="RoleName"; Expression={
    foreach($key in $standardRoles.Keys) { if($standardRoles[$key] -eq $_.RoleDefinitionId) { return $key } }
}}, RoleDefinitionId

if ($null -eq $choices) {
    Write-Host "No eligible default roles found for this subscription." -ForegroundColor Red
    return
}

# 6. Show the Dropdown
$selectedRole = $choices | Out-GridView -Title "Select PIM Role ($envName)" -OutputMode Single
if ($null -eq $selectedRole) { return }

# 7. Submit Request
$params = @{
    Action = "selfActivate"
    Justification = $reason
    RoleDefinitionId = $selectedRole.RoleDefinitionId
    ResourceId = $resourceId
    ScheduleInfo = @{
        StartDateTime = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ss.fffZ")
        Expiration = @{
            Type = "AfterDuration"
            Duration = $isoDuration
        }
    }
}

New-MgEntraPrivilegedAccessAzureResourceRoleAssignmentRequest @params
Write-Host "Success! Activation requested for: $($selectedRole.RoleName) in $envName" -ForegroundColor Green