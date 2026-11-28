# Owner acceptance and November 28 recovery

Main accepts collaborator work only after owner acceptance. All paths, including
CODEOWNERS and workflows, are owned by @ahnaineh. The active main ruleset requires
a PR, one code-owner approval, dismisses stale approvals after new commits, and
requires resolved review threads. Direct collaborator pushes, deletion and force
pushes are blocked. Only repository admins can bypass, through a PR only; the
only current admin is the owner. This lets the owner merge their own work without
fabricating a self-review. Collaborator feature-branch write access is unchanged.
The write-role collaborator cannot edit repository rules. Changes to ownership
must be reviewed using the policy on the PR's base branch.

## Audited boundary

Owner-approved baseline: bf71662588f3175439da98fee0dd970a14cc74a5, including
PRs 22 and 28–31 and all earlier integrated work. Do not revert those changes.
The next eight first-parent commits are linear, authored and committed by GitHub
user by-aseel, with no associated PR or recorded owner acceptance:

| Original commit | Change |
| --- | --- |
| cd8eb2328da9d6796ffa008e8effdf83f55ace2c | Windows Yari branding |
| 6835cba6644d076500c72152420033241156f67d | Linux branding |
| 43119d84936f69ecb004a43ae68954fb1587a659 | Typography and model choices |
| ad6cb9591a36b8fc672f3735b39fa540a8b76684 | Composer and navigation |
| b7d7c3769a1a0e0a9835cb03320761743762bcae | Windows capture and feature tour |
| f1a5d620dfdf22be2b70068de4f43aeac63e6fbb | Welcome and pointer |
| 9380165ecce3d1888cc9ee6d89c0da66671e04a2 | Audio gaps |
| 0845ebb7d152356a252fff2016c6179a147ae42d | Trial report |

GitHub's retained push event records by-aseel directly advancing main from the
baseline to ad6cb959 on November 27. Later commits appear directly on main;
the retained event feed does not supply their push actor. Author identity alone
is not proof of push identity. No owner acceptance was found for these eight.
PR22 was authored by by-aseel and merged by ahnaineh; it is preserved. Older PR21
is inside the expressly approved baseline and is also preserved.

Eight additive revert commits restore the exact baseline tree:
a9f125a33387f359e8ecc6d5067207f1a63a343d. Governance files are added separately.
No history is rewritten, and no collaborator branch is removed or moved.

## Recovery and proposing the work again

Before reverting, remote readback verified these existing branches:

- codex/windows-desktop-app: ad6cb9591a36b8fc672f3735b39fa540a8b76684
- codex/yari-animated-home: 0845ebb7d152356a252fff2016c6179a147ae42d

Additional remote recovery branches were created and verified at the same SHAs:
recovery/aseel-windows-desktop-ad6cb959 and recovery/aseel-yari-home-0845ebb7.
These retain every original change.

To propose a selection again, create a NEW feature branch from current main and
cherry-pick the desired original commits in chronological order, resolving any
conflicts against current code. Open a PR for owner review. To reintroduce the
entire series, revert the eight rollback commits in reverse order on that new
branch. Do not simply merge an old branch: Git already regards its commits as
ancestors, so that will not restore their reverted changes. Keep feature areas
separate when possible so the owner can accept them independently.

## Verification

The GitHub API accepted active ruleset 28293592 on this private, user-owned repo.
The token has repo/workflow scopes and the authenticated owner has admin rights.
The user API did not expose a plan name; successful active-rule creation and
effective branch-rule readback are the capability evidence, not a guessed plan.
There were no preexisting rulesets or classic main protection to overwrite.
Only admin PR bypass is configured; write-role collaborators have none.
No collaborator credentials were used to simulate a rejected push. Enforcement
claims are based on effective GitHub rule readback, not an impersonated test.
