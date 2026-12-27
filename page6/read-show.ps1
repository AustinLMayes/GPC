$ProgressPreference='SilentlyContinue'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false
$p = (Get-CimInstance Win32_Process -Filter "Name='sqlservr.exe'" | ? { $_.CommandLine -match 'ObsidianCS_Onyx' } | Select -First 1).CommandLine
if ($p -notmatch '-s(LOCALDB#\w+)') { throw 'LocalDB instance not found, is Onyx running?' }
$c = New-Object System.Data.SqlClient.SqlConnection "Server=np:\\.\pipe\$($Matches[1])\tsql\query;Database=ShowData;Integrated Security=true;ApplicationIntent=ReadOnly;Connect Timeout=10"
$c.Open()
function Rows($sql) {
  $cmd = $c.CreateCommand(); $cmd.CommandText = $sql
  $r = $cmd.ExecuteReader()
  while ($r.Read()) {
    $row = [ordered]@{}
    for ($i = 0; $i -lt $r.FieldCount; $i++) { $row[$r.GetName($i)] = if ($r.IsDBNull($i)) { $null } else { $r.GetValue($i) } }
    [pscustomobject]$row
  }
  $r.Close()
}
$show = [ordered]@{
  taken = (Get-Date -Format s)
  show = (Rows "SELECT COALESCE(textValue, CONVERT(nvarchar(80), value)) AS name FROM Settings WITH (NOLOCK) WHERE path = 'Show' AND name = 'name'").name
  MatrixV2 = @(Rows "SELECT MatrixPage, MatrixPosX, MatrixPosY, MatrixCueListId, OverRideCueList, FunctionAssignments FROM MatrixV2 WITH (NOLOCK) WHERE MatrixPage = 6 ORDER BY MatrixPosX")
  CueListsV3 = @(Rows "SELECT CueListId, VisCueListId, CueListName FROM CueListsV3 WITH (NOLOCK) ORDER BY CueListId")
  CueValuesV3 = @(Rows "SELECT CueListId, Row, CueId, CueName, CONVERT(nvarchar(max), MacroData) AS MacroData FROM CueValuesV3 WITH (NOLOCK) WHERE CueId IN (100, 200) ORDER BY CueListId, Row")
}
$c.Close()
$show | ConvertTo-Json -Depth 4 -Compress
