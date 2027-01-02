# Security Policy

## Report a Vulnerability

Report vulnerabilities privately, and never in a public issue, discussion or pull request.

To report one, open a [private vulnerability report](https://github.com/hiteacheryouare/veritas/security/advisories/new) on this repository. Only you and the maintainers can see it.

Include whatever you have:

- what an attacker gains, and what access they need to begin
- the Veritas version (**Veritas › About Veritas**), and your operating system and its version
- the steps to reproduce, with the expected and the observed behavior
- a proof of concept, if you have one

**Never include a real budget, export, bank file or statement.** Reproduce the problem with a sample budget from [`fixtures/synthetic/`](https://github.com/hiteacheryouare/veritas/tree/mega/fixtures/synthetic), or with a file made up for the purpose.

## What to Expect

Veritas is maintained by one person, unpaid. Reports are acknowledged as soon as reasonably possible and handled in order of severity. There is no guaranteed response, fix or disclosure timeline.

We will tell you when a fix is released, and we will credit you in the release notes and the advisory unless you ask us not to. Allow a reasonable time for a fix to ship before you publish. There is no bug bounty.

## Supported Versions

Veritas is in alpha. Only the latest release and the tip of `mega` receive security fixes, and fixes are not backported.

| Version | Supported |
|---|---|
| The latest release, or `mega` | ✅ Yes |
| Any earlier release | ❌ No. Update to the latest |

## Threat Model

Veritas keeps a person's or a household's financial records on their own device. The macOS app runs in the App Sandbox without network access, and so does its Magic Money helper.

### In scope

- Any way for the app or the helper to open a network connection, or to send data anywhere
- Escaping the App Sandbox, or reading or writing files outside the ones the person chose, the app's own container and the shared Magic Money folder
- A gift or transit card number or PIN appearing in any export, backup, snapshot, log or Magic Money answer
- An AI app, through the helper, changing a budget without the person's approval, or reading a budget, account or envelope the person has not shared
- A crafted file (an Actual or YNAB export, an OFX, QFX, QIF or CSV file, a `.veritas` budget or an AI reply) that crashes the app, corrupts a budget, writes outside its destination or runs code

### Outside the threat model

- **Someone who can sign in to your user account.** Anyone or anything that can read your files can read a budget you keep there. Protect the account with a password, and turn on your operating system's disk encryption, such as FileVault.
- **Other apps you run.** While Magic Money access is on, the copy the helper reads sits in `~/Library/Application Support/Veritas Bridge`, where other apps running as you may be able to read it, just as they can read the budget file itself.
- **What an AI app does with what it reads.** That is governed by the company that makes it.
- **Folders that a sync service copies.** A budget or backup in iCloud Drive, Dropbox or OneDrive is protected by that service.
- The Veritas website, which is static pages on GitHub Pages, and GitHub's own infrastructure.

If you are unsure whether something is in scope, report it privately.
