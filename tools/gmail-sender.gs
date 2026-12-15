/* Sir Fazil's Gmail sender (Google Apps Script, in fazil.maniya89@gmail.com).
   The website's server posts each login / payment email here; the script sends it from Sir's own Gmail, so every
   email shows in his Sent folder under the label "Portal emails".

   Set up once (5 minutes, signed in as Sir):
     1. script.google.com → New project → paste this file → replace PASTE_SECRET_HERE with the secret you were given.
     2. Deploy → New deployment → type "Web app" → Execute as: Me · Who has access: Anyone → Deploy → Allow access.
     3. Copy the Web app URL (ends in /exec) and send it to the developer.
   A free Gmail account can send about 100 emails a day this way; the website stops at 90 and sends the rest next morning. */
const SECRET = 'PASTE_SECRET_HERE';
const FROM_NAME = 'Sir Fazil Maniya';
const LABEL = 'Portal emails';

function doPost(e) {
  try {
    const b = JSON.parse(e.postData.contents || '{}');
    if (!b.secret || b.secret !== SECRET) return out({ ok: false, error: 'secret' });
    if (!b.to || !/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(b.to)) return out({ ok: false, error: 'Invalid email' });
    GmailApp.sendEmail(b.to, String(b.subject || '').slice(0, 200), String(b.text || ''), {
      htmlBody: String(b.html || ''), name: FROM_NAME, replyTo: Session.getActiveUser().getEmail()
    });
    try {
      Utilities.sleep(1500);
      const t = GmailApp.search('in:sent to:' + b.to + ' newer_than:1d', 0, 1);
      if (t.length) t[0].addLabel(GmailApp.getUserLabelByName(LABEL) || GmailApp.createLabel(LABEL));
    } catch (x) { /* the label is a nice-to-have */ }
    return out({ ok: true, left: MailApp.getRemainingDailyQuota() });
  } catch (err) {
    return out({ ok: false, error: String(err && err.message || err).slice(0, 200) });
  }
}
function doGet() { return out({ ok: true, alive: true }); }
function out(o) { return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON); }
