# Quicklinks

Set `quicklinks.enabled = true` and define links in `settings.toml`. A Quicklink can open a URL, a
file, a folder, a network resource or a deeplink. Find a link in root search or **Search Quicklinks**,
or assign it a global shortcut.

## Invariants

- The configuration file owns the catalog. An invalid record leaves the previous catalog in place.
- An explicit UUID keeps the identity and shortcut stable across renames.
- An entry with `enabled = false` cannot open from the launcher or its shortcut.
- The template engine expands fields once before opening the destination.

## Configuration

Enable the feature under `[quicklinks]` and add one `[[quicklinks.items]]` table per link.

```toml
[quicklinks]
enabled = true
showInLauncher = true

[[quicklinks.items]]
name = "Example"
link = "https://example.com"
shortcut = "ctrl+option+cmd+e"
```

Each item needs a `name` and `link`. Set `openWith` to an app bundle identifier or `icon` to an
SF Symbol. `enabled` and `showInLauncher` default to true. A hidden item can still appear in
**Search Quicklinks** and use its shortcut. Set a UUID under `id` to keep the same identity across
renames. Otherwise the name supplies a stable ID.

Run **Reload Configuration** to apply edits. Remove a table to remove that quicklink, or use
`items = []` under `[quicklinks]` to clear the library. One invalid record leaves the previous
catalog in place.

## Destinations

`QuicklinkDestination.detect` decides what a link is from its shape alone — no filesystem or Launch
Services read — which is what keeps it pure and covered by `Tests/QuicklinkTests.swift`. In order:

| Shape                                                  | Result                                                            |
| ------------------------------------------------------ | ----------------------------------------------------------------- |
| `~/…`, `/…`, `file://…`                                | `.path`, tilde expanded against the injected home                 |
| `http:` · `https:`                                     | `.web`                                                            |
| `smb:` · `afp:` · `nfs:` · `ftp:` · `sftp:` · `ftps:`  | `.network`                                                        |
| any other `scheme:`                                    | `.deeplink` (`spotify://`, `slack://`, `shortcuts://`, `mailto:`) |
| a bare host with a letter-led TLD (`github.com/a?b=c`) | `.web`, `https://` prepended                                      |
| anything else                                          | nothing — the link is rejected                                    |

A `.deeplink` in Tinycast's own scheme never leaves the process: `QuicklinkCoordinator` hands it to
`DeepLinkCoordinator` as `source: .tinycast`, so it runs without asking and without activating
Tinycast. See [deeplinks.md](deeplinks.md).

Two false positives are excluded deliberately, because both are commoner than the schemes they would
shadow: a one-letter "scheme" is a Windows drive letter, and a `scheme:` whose remainder is all
digits is a `host:port`. A literal space is rescued by encoding it; anything else illegal is a real
error, since blanket re-encoding would corrupt the `%xx` the template engine already produced.

The detected kind decides the icon a row draws when the quicklink has no icon of its own, and
`usesURLEncoding` decides whether substituted values are percent-encoded. That question is answered
from the link's **prefix**, not from a parsed destination, because the encoding has to be chosen
before the placeholders are resolved.

## Placeholders

`QuicklinkTemplate` resolves arguments, selected text, clipboard text and history offsets,
dates and times, and UUIDs. Quicklinks read selected text through Accessibility, with a temporary
⌘C fallback for apps that do not expose their selection. The fallback restores the pasteboard and
keeps the temporary copy out of Clipboard History.

```text
https://google.com/search?q={argument}
https://github.com/search?q={argument name="Repository"}
https://translate.google.com/?text={selection}
https://chat.openai.com/?q={clipboard}
~/Notes/{date format="yyyy-MM-dd"}.md
```

**Values going into a URL or deeplink are percent-encoded automatically**, so a search term with a
space or an `&` can't truncate the destination. Encoding is applied _after_ the modifier pipeline, so
`| uppercase` can't rewrite the `%xx` hex, and it is skipped when the template already spoke for
itself — `| raw` opts out, `| percent-encode` has done it once already. A local path is never
encoded: `%20` in a path is a literal, not a space.

`| raw` opts out of more than the escaping. Whether a link is a website, a path or a deeplink is
decided by `QuicklinkDestination.detect` on the **expanded** text, so an unencoded substituted value
that begins with a scheme picks the destination kind — a `{clipboard | raw}` holding `file:///…`
resolves to a local path rather than to the web link the template looked like. Encoding is what
normally prevents that, which is why `| raw` is a deliberate authoring choice and not a default.

`{selectedText}` is accepted as an alias for `{selection}`, so a link pasted from Raycast's docs
works unchanged. `{selection}` stays the canonical spelling and is the only one the editor's
**Insert Placeholder** menu writes. `{query}` is accepted as an alias for `{argument}` for the same reason;
a Raycast import rewrites it to `{argument}` before the row is stored.

## Launcher actions

Use Return to open a Quicklink. If an argument is required, the launcher presents its input beside
the search field. In **Search Quicklinks**, ⌘↵ bypasses an app configured in `openWith`. The actions
menu can copy the link or reveal a local file in Finder.
