# Codemagic MFi variable setup

`Tools/codemagic_mfi.py` uploads the local MFi identity as encrypted variables to the Codemagic app used by this repository. It creates the `carwithin-mfi-identity` group if needed, then creates or updates the three expected variables. It never prints their values.

Requirements:

- Python 3 and `cryptography` (`python3 -m pip install cryptography`)
- The MFi files in `App/BundledIdentity/`
- A Codemagic API token from Account settings → API token

Set the token in your shell, then run:

```sh
export CM_API_TOKEN='your-codemagic-api-token'
python3 Tools/codemagic_mfi.py
unset CM_API_TOKEN
```

The token is read only from the environment. The command validates the certificate chain and matching private key locally before uploading. You can override the app id, group name, or identity directory with `--app-id`, `--group`, or `--identity-directory`.

Codemagic secure variables cannot be read back through the API. The CLI therefore reports only which variable names were created or updated.
