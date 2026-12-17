# Contributing

Each teammate owns one part file. Work in your own branch and open a pull request.

## Branch names

One branch per person, named `part-N-firstname`:

- `part-1-mohamed-hussein`
- `part-2-mohamed-essam`
- `part-3-abdullah-hamada`
- `part-4-abdelaziz-ahmed`
- `part-5-basant-saleh`
- `part-6-mariam-mohamed`

## What you may change

- Your own file under `parts/`.
- Your own row in the README table.

Nothing else: no other person's part file, no README prose, no other rows.

## Pull request title

`Part N — <title>`, for example `Part 2 — Restricted views and flow control`.

## Rules for the SQL

- Keep the statements in the order they run in the install script.
- Never put passwords, connection strings or server names in a file. Placeholders such as `<password>` stay placeholders.
- The install script (`install/00_install_full.sql`) is not part of this repository. Do not add it here and do not edit it.
