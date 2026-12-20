---
status: accepted
date: 2026-12-17
decision-makers: [Emil]
consulted: [D-212, D-236, "the red team of this record"]
---

# D-248 · The Enterprise key and both standby keys are kept in 1Password, the Enterprise key in one vault and the standbys in another

*Superseded in part by
[D-254](0254-enterprise-licenses-are-signed-online-by-a-key-that-signs-no-license-without-reports-and-none-past-15-months-and-a-closed-network-key-stays-offline.md)
(accepted, 20 December 2026, not built yet):* the three keys below are deleted. The EE key's vault
holds the new closed-network key, the standbys' vault holds the two new recovery keys, and the new
Enterprise key that signs other EE licenses is a secret of the license server.

## In short

EmpoweredHouse signs each paid EHOS license by hand, with a key that only the founders keep. An
earlier decision kept that key, and a spare key for each edition, offline, on separate media. The
founders now keep the three keys in their password manager instead: the paid license key in one
vault, the two spare keys in another. No storage medium can be lost, and the second founder gets a
copy without a handover. The cost is that the keys are now on networked devices. Anyone who
controls the password manager account, or a laptop while it signs, can copy a key. This record
lists who that is, and what limits the harm.

## Context and problem statement

Amends
[D-236](0236-community-licenses-are-signed-online-with-a-secret-of-the-license-server-and-enterprise-licenses-offline-with-a-key-the-founders-keep.md)
where it says the Enterprise (EE) key and the standby keys are kept offline: its second decision
driver, "The EE key", "The standby keys" (a new standby is no longer "made and kept offline"), the
consequences that name the offline place (among them the mitigation that keeps the standby keys
apart from the EE key "and from each other, offline"), the fourth item of its Confirmation, and
every other place where it says a key is kept offline. Amends
[D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)
where it says the same: a new standby key is no longer "made and kept offline", and the mitigation
of its consequence on a leaked key no longer holds as written, since the key that signs EE licenses
now enters a networked service. Where D-212 and D-236 say a founder signs "offline", it now means
with `ehos_license`'s offline signer, on a founder's laptop, the key read from 1Password. The rest of both records stays: which key signs which license, the
CE key as a secret of the license server, how a standby comes into use, and how a leak is revoked.

On 17 December 2026 a founder made the six keys that
[#2665](https://github.com/EmpoweredHouse/eh-os/issues/2665) needs, as `ehos_license`'s
[`docs/deployment.md`](https://github.com/EmpoweredHouse/ehos_license/blob/main/docs/deployment.md)
says, on the founder's own laptop and not offline. The page's step that encrypts each offline key
with a passphrase was not taken. Offered separate encrypted media for the three keys that D-236
keeps offline, the founder chose 1Password instead, and stored them there the same day. Each key is
a 1Password document, the PEM file as `openssl genpkey` wrote it, unencrypted. The two vaults that
hold them are in a 1Password account on the domain of a company that the founders own, and the
founder alone is a member of them. `contract_kek` was then in the EE key's vault; the third vault
below is made for it.

## Decision drivers

- A key that can turn on an Enterprise feature is not lost when one person, one device or one
  storage medium is.
- A founder can sign an EE license without fetching a medium, so an EE license does not wait for
  where the medium is.
- No vault holds the EE key and its standby together, so a vault shared by mistake does not give
  both. While one account and its members reach both vaults, this does not stop a takeover of
  that account, its administrators or a member's device.
- Who can read each key is written down, as D-236 asks.

## Considered options

1. Offline, each key on a medium of its own (D-236 as written; on 17 December, encrypted media
   with a passphrase in 1Password were offered)
2. 1Password for the EE key only, both standbys offline on a medium of their own
3. 1Password, all three keys in one vault
4. 1Password, the EE key in one vault and both standbys in another
5. 1Password, as option 4, with each PEM encrypted by a passphrase kept outside 1Password

## Decision outcome

Chosen option: **"1Password, the EE key in one vault and both standbys in another"**, because the
founders keep no storage medium at all, a second founder can be given a vault rather than a copy,
and no vault holds a key together with the standby that replaces it. Keeping no medium is the
founders' choice, not something a driver requires: option 2 meets the second and third drivers,
meets the first if the standbys' medium is kept twice, and keeps the standbys off networked
devices.

- **Where.** Three vaults, each with nothing else in it:
  - the EE key;
  - the CE standby and the EE standby;
  - the license server's `contract_kek` and the public keys, so a person who recovers the server's
    personal data is not given a key that signs.

  The CE key stays as D-236 says: a secret of the license server's production environment. This
  record adds that the founder's copy is destroyed once the secret is set, and that the CE key is
  in no vault.
- **Who.** Only the founders are members of the vaults, and each vault has at least two members, so
  no key is lost with one person's account. No one but a founder can manage access to the vaults
  or recover a member's 1Password account.
- **How a key is used.** A founder signs with `ehos_license`'s offline signer, passing the key from
  1Password through a pipe, so it is never written to a file: `--key <(op document get …)`. The
  laptop is owned by EmpoweredHouse or by the founder, with its disk encrypted, and managed by no
  other organisation.
- **A replaced key.** When a key is replaced, its document is deleted, emptied from Recently
  Deleted, and no item's history keeps it.
- **What a leak means.** A copy of one of the three keys is a leak, as D-236 says, and is revoked as
  D-236 says.

### Consequences

- Good, because no medium can be lost, broken or left behind.
- Good, because a second founder becomes able to sign, or to revoke, when added to a vault, with no
  copy carried between them.
- Good, because an EE license waits only for a founder with a laptop, not for a founder with a
  medium.
- Good, because losing EmpoweredHouse's installation, its OpenBao or its backups still loses none
  of the three keys.
- Bad, because the keys are on networked devices, against D-236's second driver: every device that
  holds the 1Password account, and the laptop each time it signs, can give a key away. Malware on a
  founder's laptop while 1Password is unlocked can read the documents. Mitigation: only the
  founders' own laptops, and each key read only through a pipe when it signs.
- Bad, because the readers of the EE key and the standbys are now:
  - the members of each vault;
  - on a 1Password Business or Teams account, its owners and administrators, who can manage vault
    access, and its recovery group, which can restore a member's access and may hold the vaults'
    keys (not verified here);
  - whoever can reset a member's sign-in: the account's identity provider, if it unlocks with SSO,
    and whoever controls the mailbox its recovery goes to;
  - anyone who takes over a member's account, with its password and secret key, or an unlocked
    device of theirs;
  - anyone a member shares an item with by link, and any export of the account;
  - any service account or Connect token that reaches the vaults, and any process of a member's
    while an `op` session is authorized;
  - each laptop where a key was used, and its administrators;
  - the laptop where the keys were made, its disk and its backups, until the files are deleted and
    the backups that hold them expire.

  1Password's end-to-end encryption keeps the provider's servers out, not its client software: the
  apps, the browser extension and the `op` CLI, and whoever can ship an update of them, read what
  they show on each device.
- Bad, because the vaults are split inside one account: whoever controls that account or a
  member's device reaches all three. The split stops only a vault shared by mistake, or a later
  member given one vault and not the other. Accepted by the founders on the ground that, besides
  them, no one is an owner, an administrator or in the recovery group of that account, which the
  Confirmation checks. Owning the company does not make that true by itself.
- Bad, because the documents are unencrypted PEM files: 1Password's access is the only lock.
  Option 5 would add a second lock.
- Bad, because both standbys share one vault, and each standby signs licenses as soon as a release
  carries it (D-236). Whoever reads that vault can sign an EE license for any period, sign CE
  licenses, and revoke both signing keys. A forged revocation of the EE key, delivered by a
  compromised license server, turns off every EE license at each installation that reports. Signing
  those licenses again needs the EE standby, which the forger holds, so the way out is a release
  with new keys and an upgrade of each installation. Only a release can revoke the standbys. D-236 kept them apart from each other and offline; option 2 would keep them
  offline. Accepted by the founders on 17 December 2026, who keep no medium.
- Bad, because when this record was written, every vault had one member. Until a second founder is
  added, losing that founder's 1Password account loses the EE key, both standbys and
  `contract_kek`: no EE license can be signed or revoked, and the personal data that the license
  server keeps encrypted cannot be read. The Confirmation below fails until then.

### Confirmation

Recorded on [#2665](https://github.com/EmpoweredHouse/eh-os/issues/2665) when the vaults are set
up, and again at each security review, in place of D-236's "the EE key and the standby keys are
kept offline". It fails unless each holds:

- each vault has only founders as members, and at least two;
- each vault holds only what "Where" lists for it, no other vault or item of the account holds any
  of the six keys, and no vault holds the CE key;
- no replaced key is left in a document's history or in Recently Deleted;
- no one but a founder can manage access to the vaults or recover a member's account: the
  account's owners, administrators and recovery group, its identity provider, and the mailbox its
  recovery goes to;
- no share link, service account or Connect token reaches any of the three vaults;
- each key document's public key is the `x` of its `kid` in `priv/licensing/keys.json`, with the
  edition and role its title names;
- the key files were deleted from the laptop that made them; the record names each backup and
  sync that was on while they were there, and the date its copy expires. This item fails until
  the last of those dates.

The tests D-236 names stay as they are: they check which key signs which license, not where a key
is kept.

## Pros and cons of the options

### Offline, each key on a medium of its own (D-236 as written)

- Good, because no networked device holds a key, so no malware and no account takeover reaches one.
- Bad, because a medium can be lost, broken or left behind, and each EE license waits for a founder
  with the right medium.
- Bad, because a second founder needs a second set of media, made and carried by hand.

### 1Password for the EE key only, both standbys offline

- Good, because the EE key is at hand for signing, which is the only key used in normal operation.
- Good, because the standbys, which sign licenses and revoke both signing keys, stay off networked
  devices, and are needed only after a leak.
- Bad, because the founders keep a medium, which they chose not to.

### 1Password, all three keys in one vault

- Good, because it is the simplest to set up and to use.
- Bad, because one vault, shared by mistake, gives the EE key and the standby that would revoke it.

### 1Password, the EE key in one vault and the standbys in another (chosen)

- Good, because the EE key and its standby are in different vaults.
- Bad, because the vaults share one account and its members, the two standbys share a vault, and
  the keys sit on networked devices.

### 1Password, with each PEM encrypted by a passphrase kept outside 1Password

- Good, because a copy of a vault alone gives no key, and the signer's flow takes it as it is:
  `--key <(op document get … | openssl pkey)`.
- Bad, because a passphrase that a founder remembers is lost with that founder, against the first
  driver, and one kept elsewhere is one more place to keep.

## More information

Decided by the founder on 17 December 2026, under
[#2665](https://github.com/EmpoweredHouse/eh-os/issues/2665), while following `ehos_license`'s
`docs/deployment.md`. The keys were already in 1Password when this record was written.
`ehos_license`'s `docs/deployment.md` and `signer/README.md` change with it, and its
[`docs/keys-and-incidents.md`](https://github.com/EmpoweredHouse/ehos_license/blob/main/docs/keys-and-incidents.md)
says where each key is and what the founders do in each incident.

The red team of this record, one round on 17 December 2026, is reported in the pull request that
proposed it. It brought the
split's limits, the readers of an account on a company's domain, option 2, the laptop where the
keys were made, `contract_kek`'s own vault, the standby vault's power to revoke the EE key, the
amendment of D-212, and the checks of the Confirmation.

Revisit at the security review of EmpoweredHouse's installation that D-236 names, when the vaults
move to another account, or when EE licenses are sold through a web page.
