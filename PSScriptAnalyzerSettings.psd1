@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # The report and the WinSxS tool are console programs: writing to the
        # host, in colour, is their whole job.
        'PSAvoidUsingWriteHost',
        # Burrow confirms every deletion with its own dialog listing exactly what
        # will go; -WhatIf/-Confirm plumbing on internal functions adds nothing.
        'PSUseShouldProcessForStateChangingFunctions',
        # Get-Targets, Get-TreeBytes, Find-BuildArtifacts read better plural.
        'PSUseSingularNouns',
        # robocopy and pnputil exit codes are reset on purpose
        # ($global:LASTEXITCODE = 0): they report findings, not failure.
        'PSAvoidGlobalVars',
        # Best-effort probes (an unreadable folder, a locked file) are expected,
        # and their outcome is counted and logged by the caller.
        'PSAvoidUsingEmptyCatchBlock',
        # WPF event handlers take (sender, args) whether they use them or not.
        'PSReviewUnusedParameter',
        # Variables assigned in one dot-sourced file are read in another, which
        # the analyzer cannot see.
        'PSUseDeclaredVarsMoreThanAssignments'
    )
}
