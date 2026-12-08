Here is some content to ingest into the Obsidian vault.
The vault's root is in the NOTES_VAULT environment variable (run
`printenv NOTES_VAULT`; a leading ~ means the home directory). If it is unset or
that directory does not exist, ask the user where to save rather than guessing.

If it is a file path or URL, read or fetch it first. Identify how to classify
and categorize it, what tags it should have, and which directory it belongs
in; follow the vault's existing frontmatter conventions (type, status, tags,
created) and use a descriptive kebab-case filename. Link related notes with
[[wikilinks]] where you find them, and preserve the source (URL or file
path) in the note.

If unsure, file it in Inbox/ and/or ask the user for additional context.
Summarize rather than dump raw content.
