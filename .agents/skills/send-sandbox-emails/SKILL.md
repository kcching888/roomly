---
name: send-sandbox-emails
description: Trigger Roomly's Supabase send-notifications Edge Function to deliver queued booking and payment emails to the Mailtrap Sandbox. Activate when the user says "send sandbox emails", "flush email queue", "dispatch emails", or asks to trigger queued Roomly emails.
---

# Send Sandbox Emails

When the user asks to **"send sandbox emails"** or **"flush email queue"** in this repository:

1. Run the helper script with network access (`BypassSandbox: true` on Windows):
   ```powershell
   .\scripts\send_sandbox_emails.ps1
   ```
   The script automatically looks up `NOTIFICATION_WEBHOOK_SECRET` from:
   - `-Secret` parameter,
   - `$env:NOTIFICATION_WEBHOOK_SECRET`, or
   - `supabase/.env.mailtrap.local`.
   *(Do not print or commit secret values.)*

2. If the script prompts for `NOTIFICATION_WEBHOOK_SECRET` or returns HTTP `401 Unauthorized`, tell the user to pass their secret or rotate it with:
   ```powershell
   supabase secrets set NOTIFICATION_WEBHOOK_SECRET="<new-secret>" --project-ref pfpfjbgbmgfcrznweyih
   ```

3. Report the JSON result (`queued`, `sent`, `failed`) concisely back to the user.
