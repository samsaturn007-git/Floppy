# Floppy Guides

This stateless HTTP worker exposes only the 21 public articles shared by the Mac app and the website. The desktop agent and user journal are separate. The worker has no disk access, account credentials, analytics or file tools.

- After editing `Sources/Core/Guides.swift`, run `Scripts/export-guides.sh` from the project root. Check the output with `Scripts/export-guides.sh --check`.
- Run `node GuideService/test.mjs` for in-process requests against the worker.
- For a local HTTP preview, run `npx wrangler dev` in this directory. Point a Streamable HTTP client at the local URL printed by Wrangler with `/mcp` appended. The worker supports JSON POST requests, including `initialize`, `tools/list`, `list_guides` and `read_guide`. It uses no session state or event streams.
- The included configuration has no production route. Hosting requires a separate deployment. For clients sending a browser Origin header, the worker accepts its own origin or an explicitly configured `ALLOWED_ORIGIN` value. Hosting providers can receive connection metadata.
