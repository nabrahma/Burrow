## What and why

## Checklist

- [ ] `Invoke-Pester .\tests` passes in **Windows PowerShell 5.1** and **PowerShell 7**
- [ ] `Invoke-ScriptAnalyzer` is clean
- [ ] New or changed targets have honest `What` / `Impact` text and the right `Risk`
- [ ] `docs/TARGETS.md` regenerated (`tools\Export-TargetDocs.ps1`) if targets or Purge rules changed
- [ ] Every new delete path goes through `Assert-SafePath` at deletion time and honours Recycle Bin mode
- [ ] `CHANGELOG.md` updated under **Unreleased**
