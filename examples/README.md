# Examples

Each example reads the API token from `QUALITHM_API_TOKEN`. Create one in the Qualithm app, on the
team page under **API tokens**.

| Example                                   | Description                                                                                        |
| ----------------------------------------- | -------------------------------------------------------------------------------------------------- |
| [`list-devices`](list-devices/main.swift) | List the devices in the token's team, and report a `PlatformError`                                 |
| [`smoke`](smoke/main.swift)               | Check the client against a live API: create a scope, retry it, page through a list, then delete it |

```bash
QUALITHM_API_TOKEN=<your-api-token> swift run list-devices
QUALITHM_API_TOKEN=<your-api-token> swift run smoke
```
