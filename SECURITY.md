# Security policy

Burrow deletes files, so the most serious bugs it can have are ones that make it
delete something it should not. Please treat those as security issues.

## Reporting

**Please do not open a public issue.** Report privately through GitHub:
**Security > Report a vulnerability** on this repository. Include the Burrow
version, your Windows version, what you did, and the relevant lines from
`%LOCALAPPDATA%\Burrow\logs` (remove anything personal).

You should get a reply within a week. Fixes for confirmed issues are released as
soon as they are ready, and you will be credited unless you would rather not be.

## What counts

- Burrow deletes, or offers to delete, anything that was not listed and ticked.
- Anything gets past the path guard, the whitelist, the 24-hour guard, or the
  Explore refusals.
- A permanent delete happens while Recycle Bin mode is on.
- A junction or symlink leads a delete outside the location being cleaned.
- `-Report` changes anything on disk.
- A target is rated `safe` but deleting it loses data or breaks a program.

## Supported versions

Only the latest release receives fixes.
