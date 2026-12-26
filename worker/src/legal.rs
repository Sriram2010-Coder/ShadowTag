pub const PRIVACY_HTML: &str = r#"<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>ShadowTag — Privacy Policy</title>
  <style>
    body { font-family: system-ui, -apple-system, sans-serif; background: #090707; color: #f5f2f0; margin: 0; padding: 32px 20px; line-height: 1.65; }
    .wrap { max-width: 760px; margin: 0 auto; }
    h1 { font-size: 28px; margin-bottom: 6px; color: #fff; }
    h2 { font-size: 18px; margin-top: 28px; color: #FF5E55; }
    p, li { color: #cbc4c1; font-size: 15px; }
    a { color: #5CE1E6; }
    .tag { display: inline-block; padding: 4px 10px; border-radius: 99px; background: rgba(255,46,35,0.16); color: #ff8c85; font-size: 12px; font-weight: 700; margin-bottom: 14px; }
  </style>
</head>
<body>
  <div class="wrap">
    <span class="tag">SHADOWTAG PRIVACY POLICY</span>
    <h1>ShadowTag Privacy Policy</h1>
    <p>Effective Date: December 26, 2026</p>
    <p>ShadowTag ("we", "our") is a real-world outdoor GPS hide-and-seek game. This policy explains what data the ShadowTag Android app and multiplayer service process, why we collect it, and how you can delete your data.</p>

    <h2>1. Minimum Age Requirement</h2>
    <p>ShadowTag is intended for players aged <strong>13 and older</strong>. We do not knowingly collect personal information from children under 13.</p>

    <h2>2. Data We Collect &amp; Why</h2>
    <ul>
      <li><strong>Precise Location (GPS):</strong> Collected only while you are inside an active multiplayer match room to display your position on the tactical map, detect safe-zone bounds, and generate Runner radar pings. Match coordinates exist only in ephemeral match room memory and are erased automatically when all players leave the room.</li>
      <li><strong>Microphone (Walkie-Talkie Audio):</strong> Audio is captured only while you press and hold the Push-to-Talk button during a match, processed locally on your device, and relayed solely to teammates in the same match room. Audio clips are not stored on our servers.</li>
      <li><strong>Camera:</strong> Accessed strictly on-device when a Hunter taps <em>Scan Tag QR</em> to tag a Runner. Camera frames are never recorded or uploaded.</li>
      <li><strong>Health Connect (Optional Fitness Integration):</strong> If you opt in and grant Health Connect permissions, ShadowTag writes workout sessions, running distance, and calories burned after a match. We do not read unrelated medical records, sell health data, or use it for advertising. ShadowTag's use of Health Connect data adheres strictly to the <strong>Google Health Connect Permissions Policy</strong>, including the <strong>Limited Use</strong> requirements.</li>
      <li><strong>Optional Account &amp; Cloud Sync:</strong> Playing ShadowTag does not require an account. If you choose to create an account, we store your email address, salted PBKDF2-SHA256 password hash, nickname, recovery key hash, and game stats (rounds played, wins, best survival time, distance, calories) to sync across devices.</li>
    </ul>

    <h2>3. Third-Party Services</h2>
    <ul>
      <li><strong>OpenStreetMap / Esri World Imagery:</strong> Map tile requests fetch map imagery for the map view.</li>
      <li><strong>Cloudflare Workers &amp; D1:</strong> Hosts ephemeral WebSocket match rooms and optional account sync.</li>
    </ul>

    <h2>4. Data Retention &amp; Account Deletion</h2>
    <p>Match room state and coordinates are deleted as soon as players disconnect or a match room closes. Optional account data stays until you delete your account.</p>
    <p>You can permanently delete your account and all cloud-synced stats at any time inside the app (<strong>You tab → Delete Account</strong> or <strong>Settings → Delete Account</strong>) or from our web page: <a href="/delete-account">Delete ShadowTag Account &amp; Data</a>.</p>

    <h2>5. Contact</h2>
    <p>Questions or privacy requests? Contact the ShadowTag developer via our repository: <a href="https://github.com/Sriram2010-Coder/ShadowTag">github.com/Sriram2010-Coder/ShadowTag</a>.</p>
  </div>
</body>
</html>
"#;

pub const DELETE_ACCOUNT_HTML: &str = r#"<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>ShadowTag — Delete Account &amp; Data</title>
  <style>
    body { font-family: system-ui, -apple-system, sans-serif; background: #090707; color: #f5f2f0; margin: 0; padding: 32px 20px; line-height: 1.65; }
    .wrap { max-width: 560px; margin: 0 auto; }
    h1 { font-size: 26px; margin-bottom: 8px; }
    p, li { color: #cbc4c1; font-size: 14.5px; }
    .card { background: #141111; border: 1px solid #2b2626; border-radius: 16px; padding: 20px; margin-top: 20px; }
    label { display: block; font-size: 12px; font-weight: 700; color: #a89f9c; margin: 12px 0 6px; }
    input { width: 100%; box-sizing: border-box; padding: 12px; border-radius: 10px; border: 1px solid #383232; background: #090707; color: #fff; font-size: 14px; }
    button { margin-top: 16px; width: 100%; padding: 14px; border-radius: 12px; border: 0; background: #FF2E23; color: #fff; font-weight: 800; font-size: 15px; cursor: pointer; }
    #msg { margin-top: 12px; font-size: 13.5px; font-weight: 700; }
    a { color: #5CE1E6; }
  </style>
</head>
<body>
  <div class="wrap">
    <h1>Delete ShadowTag Account</h1>
    <p>Deleting your ShadowTag account permanently removes your email, password credentials, active sessions, recovery key, and cloud-synced stats (rounds, wins, survival time, distance, and calories).</p>
    <p><strong>Option 1 (In-App):</strong> Open ShadowTag → go to the <strong>You</strong> tab or <strong>Settings</strong> → tap <strong>Delete Account</strong>.</p>
    <p><strong>Option 2 (Web):</strong> Enter your email and password below to delete your account immediately.</p>
    <div class="card">
      <form id="del-form">
        <label for="email">Account Email</label>
        <input id="email" type="email" required placeholder="player@example.com" />
        <label for="password">Password</label>
        <input id="password" type="password" required placeholder="Your password" />
        <button type="submit">Permanently Delete Account</button>
        <div id="msg"></div>
      </form>
    </div>
    <p style="margin-top:20px;"><a href="/privacy">View Privacy Policy</a></p>
  </div>
  <script>
    document.getElementById('del-form').addEventListener('submit', async (e) => {
      e.preventDefault();
      const msg = document.getElementById('msg');
      msg.style.color = '#cbc4c1';
      msg.textContent = 'Deleting account...';
      try {
        const res = await fetch('/auth/delete-account', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            email: document.getElementById('email').value,
            password: document.getElementById('password').value,
          }),
        });
        const data = await res.json();
        if (res.ok && data.ok) {
          msg.style.color = '#2EE59D';
          msg.textContent = 'Your ShadowTag account and synced data have been permanently deleted.';
        } else {
          msg.style.color = '#FF5E55';
          msg.textContent = data.error || 'Could not delete account.';
        }
      } catch (err) {
        msg.style.color = '#FF5E55';
        msg.textContent = 'Network error. Please try again.';
      }
    });
  </script>
</body>
</html>
"#;
