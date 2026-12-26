# Connecting Your Unused Gmail for Password Reset OTPs

ShadowTag's Cloudflare Worker supports sending real 6-digit password reset OTPs directly from your unused Gmail account via a free **Google Apps Script Web App** (100 emails/day free, zero domain or SMTP password required). It also supports **Brevo** or **Resend** HTTP APIs.

---

## Option A: Unused Gmail via Google Apps Script (Recommended, Free)

1. Open [script.google.com](https://script.google.com/) signed into your **unused Gmail** account.
2. Click **New project** and replace the code with:

```javascript
const SECRET = "REPLACE_WITH_A_RANDOM_SECRET";

function doPost(e) {
  try {
    const data = JSON.parse(e.postData.contents || "{}");
    if (!SECRET || data.secret !== SECRET) {
      return ContentService.createTextOutput(
        JSON.stringify({ ok: false, error: "unauthorized" })
      ).setMimeType(ContentService.MimeType.JSON);
    }
    MailApp.sendEmail({
      to: data.to,
      subject: data.subject,
      body: data.text,
      htmlBody: data.html,
      name: "ShadowTag",
    });
    return ContentService.createTextOutput(
      JSON.stringify({ ok: true })
    ).setMimeType(ContentService.MimeType.JSON);
  } catch (err) {
    return ContentService.createTextOutput(
      JSON.stringify({ ok: false, error: String(err) })
    ).setMimeType(ContentService.MimeType.JSON);
  }
}
```

3. Replace `REPLACE_WITH_A_RANDOM_SECRET` with any random secret string you choose.
4. Click **Deploy → New deployment → Web app**:
   - **Execute as:** Me
   - **Who has access:** Anyone
5. Authorize the script when Google prompts, then copy the **Web app URL** (`https://script.google.com/macros/s/.../exec`).
6. Save both secrets into your Cloudflare Worker (from `/Volumes/SSD/Project AI/worker`):

```bash
npx wrangler secret put EMAIL_WEBHOOK_URL
npx wrangler secret put EMAIL_WEBHOOK_SECRET
```

---

## Option B: Brevo Free SMTP API (Alternative, 300/day)

If you prefer Brevo instead of Google Apps Script:

```bash
npx wrangler secret put BREVO_API_KEY
npx wrangler secret put EMAIL_FROM   # your verified unused Gmail address
```
