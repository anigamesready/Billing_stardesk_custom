import fs from "node:fs";
import vm from "node:vm";
import assert from "node:assert/strict";

const paths = {
  partnerHtml:"reseller-android/app/src/main/assets/index.html",
  adminHtml:"admin-androiddb-v0/app/src/main/assets/index.html",
  adminJava:"admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/MainActivity.java",
  server:"backend/android-db/server/server.mjs",
  migration:"backend/android-db/migrations/038_partner_admin_reporting.sql",
  billingMigration:"backend/android-db/migrations/004_billing_reseller_api.sql",
  installer:"backend/android-db/termux/install-stardesk-custom-v038-onecopy.sh",
  partnerJava:"reseller-android/app/src/main/java/com/anigamesready/reseller/MainActivity.java",
  partnerGradle:"reseller-android/app/build.gradle",
  adminGradle:"admin-androiddb-v0/app/build.gradle",
  partnerManifest:"reseller-android/app/src/main/AndroidManifest.xml",
  adminManifest:"admin-androiddb-v0/app/src/main/AndroidManifest.xml",
  partnerTheme:"reseller-android/app/src/main/res/values/styles.xml"
};
const src=Object.fromEntries(Object.entries(paths).map(([key,path])=>[key,fs.readFileSync(path,"utf8")]));

function parseScripts(label,html){
  const scripts=[...html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi)];
  assert.ok(scripts.length>0,label+": inline script missing");
  scripts.forEach((match,i)=>new vm.Script(match[1],{filename:label+"-"+i+".js"}));
}
parseScripts("Partner",src.partnerHtml);
parseScripts("Admin",src.adminHtml);
assert.ok(src.adminHtml.includes("function message(id,value,bad)"),"Admin message helper alias missing");
assert.ok(src.adminHtml.includes("overflow-x:hidden"),"Admin mobile horizontal overflow guard missing");
assert.ok(src.adminHtml.includes("admin-login-shell")&&src.adminHtml.includes("admin-emblem"),"Premium Admin login design/brand mark missing");
assert.ok(src.adminHtml.includes("admin-login-title")&&src.adminHtml.includes("checkGatewayConnection()"),"Admin login design/actions missing");
assert.ok(src.partnerHtml.includes("partner-login-light")&&src.partnerHtml.includes("partner-login-card"),"Partner Style 1 light login design missing");
const adminLogin=src.adminHtml.slice(src.adminHtml.indexOf('<section id="loginScreen"'),src.adminHtml.indexOf('</section>',src.adminHtml.indexOf('<section id="loginScreen"'))+10);
const partnerLogin=src.partnerHtml.slice(src.partnerHtml.indexOf('<section id="loginScreen"'),src.partnerHtml.indexOf('</section>',src.partnerHtml.indexOf('<section id="loginScreen"'))+10);
for(const id of ["username","password","loginButton","gatewayCheckButton","loginMessage","adminPasswordToggle"])assert.ok(adminLogin.includes('id="'+id+'"'),"Admin login control missing: "+id);
for(const id of ["loginUser","loginPassword","rememberSession","loginButton","loginMessage","partnerPasswordToggle"])assert.ok(partnerLogin.includes('id="'+id+'"'),"Partner login control missing: "+id);

assert.ok(src.partnerHtml.includes("partner-logo-mark")&&src.partnerHtml.includes("loginButton"),"Partner login logo/control missing");
assert.ok(src.adminHtml.includes('src="admin-login-mark.webp"')&&!src.adminHtml.includes("clip-path:polygon"),"Admin must use a free-floating logo without square masks");
assert.ok(src.partnerHtml.includes('src="partner-login-mark.webp"')&&!src.partnerHtml.includes("clip-path:ellipse"),"Partner must use a free-floating logo without square masks");
const adminLoginLogo=fs.readFileSync("admin-androiddb-v0/app/src/main/assets/admin-login-mark.webp");
const partnerLoginLogo=fs.readFileSync("reseller-android/app/src/main/assets/partner-login-mark.webp");
for(const [label,logo] of [["Admin",adminLoginLogo],["Partner",partnerLoginLogo]]){
  assert.equal(logo.subarray(0,4).toString("ascii"),"RIFF",label+" login logo is not a WebP asset");
  assert.equal(logo.subarray(8,12).toString("ascii"),"WEBP",label+" login logo is not a valid WebP asset");
  assert.ok(logo.length>8000,label+" transparent login emblem was not packaged");
}
assert.ok(src.adminHtml.includes("display:block!important")&&src.partnerHtml.includes("display:block!important"),"Login screens must top-anchor instead of centering the whole page");
assert.ok(src.adminHtml.includes("toggleAdminLoginPassword")&&src.partnerHtml.includes("togglePartnerLoginPassword"),"Login password visibility controls missing");
assert.ok(src.adminHtml.includes("login-waves")&&src.partnerHtml.includes("partner-login-waves"),"Mockup bottom wave artwork missing");
assert.ok(src.partnerJava.includes("SYSTEM_UI_FLAG_LIGHT_STATUS_BAR"),"Partner light native status bar missing");
assert.ok(src.adminManifest.includes('android:icon="@drawable/ic_admin_brand"'),"Admin launcher icon resource missing");
assert.ok(src.partnerManifest.includes('android:icon="@drawable/ic_partner_brand"'),"Partner launcher icon resource missing");
assert.ok(src.partnerTheme.includes('windowLightStatusBar'),"Partner theme needs readable dark status-bar icons");
assert.ok(src.partnerJava.includes('Color.rgb(248,247,255)')&&src.partnerJava.includes('SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR'),"Partner native status/navigation bar theme mismatch");
assert.ok(src.adminHtml.includes('id="loginMessage" class="msg admin-login-message" aria-live="polite"></div>'),"Admin initial login notice should not clutter the mockup");
assert.ok(src.partnerHtml.includes('id="loginMessage" class="msg partner-login-message" aria-live="polite"></div>'),"Partner initial login notice should not clutter the mockup");

assert.ok(src.adminHtml.includes("function legacyReportModel(type,result)"),"Legacy report data model missing");
assert.ok(src.adminHtml.includes("function renderLegacyReport(type,result)"),"Legacy report table renderer missing");
assert.ok(src.adminHtml.includes("combined_rows")&&src.adminHtml.includes("pc_rows"),"Legacy rental breakdown data contract missing");
assert.ok(src.adminHtml.includes("has_more")&&src.adminHtml.includes("total_play_seconds"),"Legacy monthly/detail report fields missing");
assert.ok(!src.adminHtml.includes('showJson("reportOutput",result)'),"Legacy reports must render data tables, not raw JSON");
assert.ok(!/\bnumber\s*\(/.test(src.adminHtml),"Admin Excel reconciliation calls undefined number() instead of num()");
assert.ok(src.adminHtml.includes('["Kas Owner — pembayaran QRIS",num(summary.gross_collected_rp)'),"Excel cash reconciliation must use defined num() helper");
assert.ok(src.adminHtml.includes('showCode("Password sementara Partner'),"Admin must reveal/copy the one-time Partner password after account create");
assert.ok(src.partnerHtml.includes("CURRENT_PASSWORD_INVALID"),"Partner current-password recovery guidance missing");
assert.ok(src.partnerHtml.includes('name="partner-current-password" type="password" autocomplete="off"'),"Partner temporary password must be isolated from autofill");
assert.ok(src.partnerHtml.includes('name="partner-new-password" type="password" autocomplete="off"'),"Partner new password must be isolated from autofill");
assert.ok((src.partnerHtml.match(/readonly onfocus/g)||[]).length===2,"Both first-change password inputs must require explicit user focus/input");
assert.ok(src.partnerHtml.includes('setAttribute("readonly","readonly")'),"Password inputs must be reset to readonly when the modal opens/closes");
assert.ok(src.partnerHtml.includes("Kolom password saat ini dan password baru terbaca sama"),"Equal-value feedback must identify the actual field-read issue");
assert.ok(src.partnerHtml.includes("p_current_password:current,p_new_password:next"),"Partner change-password request must send the current and new password separately");
assert.ok(src.billingMigration.includes("api.billing_change_password(p_session_token text, p_current_password text, p_new_password text)"),"Billing password SQL contract missing");
assert.ok(src.server.includes('billing_change_password: { auth: "billing", sql: "SELECT api.billing_change_password($1::text,$2::text,$3::text) AS result", args: ["p_current_password","p_new_password"] }'),"Billing password API argument contract mismatch");
assert.ok(src.partnerHtml.includes("togglePasswordVisibility"),"Partner password visibility control missing");
assert.ok(src.adminGradle.includes('versionCode 25')&&src.adminGradle.includes('versionName "0.5.2-admin-login-final-mockup"'),"Admin mockup-match version metadata missing");
assert.ok(src.partnerGradle.includes('versionCode 8')&&src.partnerGradle.includes('versionName "0.2.6-partner-login-final-mockup"'),"Partner mockup-match version metadata missing");
assert.ok(src.adminJava.includes("MediaStore.Downloads.EXTERNAL_CONTENT_URI"),"Admin XLSX direct Downloads writer missing");
assert.ok(src.adminJava.includes('Environment.DIRECTORY_DOWNLOADS + "/AniCoin"'),"Admin XLSX must save under Download/AniCoin");
assert.ok(src.adminJava.includes("TYPE_TEXT_VARIATION_PASSWORD"),"Password prompts must not auto-capitalize");


const routes=[
 "androiddb_v0_admin_partner_create",
 "androiddb_v0_admin_partner_account",
 "androiddb_v0_admin_partner_update",
 "androiddb_v0_admin_partner_profiles",
 "androiddb_v0_admin_partner_registrations",
 "androiddb_v0_admin_partner_registration_review",
 "androiddb_v0_admin_partner_claims",
 "androiddb_v0_admin_partner_claim_action",
 "androiddb_v0_admin_partner_reporting_summary",
 "androiddb_v0_admin_partner_reporting_rows",
 "androiddb_v0_partner_register_client",
 "androiddb_v0_partner_registrations",
 "androiddb_v0_partner_members",
 "androiddb_v0_partner_context",
 "androiddb_v0_partner_claim_create",
 "androiddb_v0_partner_history"
];
for(const route of routes){
  assert.ok(src.server.includes(route+":"),"API allowlist missing "+route);
  assert.ok(src.migration.includes("api."+route+"("),"SQL function missing "+route);
}
for(const table of [
 "partner_profiles","partner_registration_requests","partner_member_attributions",
 "partner_commission_ledger","partner_claim_requests","partner_audit_events"
]){
  assert.ok(src.migration.includes("androiddb_v0."+table),"Partner table missing "+table);
}
assert.ok(src.migration.includes("CHECK (role IN ('SUPER_ADMIN','RESELLER_ADMIN','PARTNER_ADMIN'))"));
assert.ok(src.migration.includes("rate_percent=10"));
assert.ok(src.migration.includes("v_topup_no>5"));
assert.ok(src.migration.includes("interval '24 hours'"));
assert.ok(src.migration.includes("FOR EACH ROW EXECUTE FUNCTION private.androiddb_v0_partner_commission_on_topup()"));
assert.ok(src.migration.includes("left(client_code,2)||repeat('*'"),"Partner registration code must be masked");
assert.ok(src.migration.includes("left(client_name,1)||'***'"),"Partner client names must be masked");
assert.ok(src.migration.includes("left(phone_e164,4)||repeat('*'"),"Partner phone numbers must be masked");
assert.ok(src.migration.includes("left(r.code,2)||repeat('*'"),"Partner member/history codes must be masked");
assert.equal((src.migration.match(/\^\\\+628\[0-9\]\{8,12\}\$/g)||[]).length,2,"Indonesian phone regex must use a single escaped plus");
assert.ok(src.migration.includes("REVOKE ALL ON TABLE"));
assert.ok(src.migration.includes("ENABLE ROW LEVEL SECURITY"));
assert.ok(src.migration.includes("androiddb_v0_038_partner_admin_reporting"));

for(const text of [
 "PARTNER_ADMIN","androiddb_v0_partner_context","androiddb_v0_partner_register_client",
 "androiddb_v0_partner_claim_create"
]){
  assert.ok(src.partnerHtml.toLowerCase().includes(text.toLowerCase()),"Partner UI missing "+text);
}
assert.ok(!src.partnerHtml.includes("androiddb_v0_reseller_sell_coin"),"Partner UI must not expose old stock sales API");
assert.ok(!src.partnerHtml.includes("createStockOrder"),"Partner UI must not expose stock order flow");
assert.ok(src.partnerJava.includes("AndroidKeyStore"));
assert.ok(src.partnerJava.includes("billing_refresh"));
assert.ok(src.partnerJava.includes("ani_partner_refresh_token_v1")===false,"Refresh key must be owned by Partner HTML, not native Java");
assert.ok(src.partnerHtml.includes("ani_partner_refresh_token_v1"));
assert.ok(src.adminHtml.includes("Partner & Referral"));
assert.ok(src.adminHtml.includes("reviewPartnerRegistration"));
assert.ok(src.adminHtml.includes("processPartnerClaim"));
assert.ok(src.adminHtml.includes("androiddb_v0_admin_partner_reporting_summary"));
assert.ok(src.adminHtml.includes("partner_commissions"));
assert.ok(src.adminHtml.includes("exportCoinReportXlsx"));
assert.ok(src.adminHtml.includes("androiddb_v0_admin_report_export_audit"));

assert.ok(src.partnerGradle.includes("applicationId \"com.anigames.reseller.androiddb.partnerfix024\""));
assert.ok(src.partnerGradle.includes("versionCode 7"));
assert.ok(src.partnerGradle.includes("versionName \"0.2.5-partner-mockup-match-preview\""));
assert.ok(src.adminGradle.includes("versionCode 24"));
assert.ok(src.adminGradle.includes("versionName \"0.5.1-admin-mockup-match-preview\""));
assert.ok(src.partnerManifest.includes("Ani Games Ready Partner 0.2.4 Style 1 Preview"));
assert.ok(src.adminManifest.includes("Ani Games Admin • Premium Login 0.5.0"));
assert.ok(src.adminGradle.includes('applicationId "com.anigames.billingadmin.coinrp10.fix050"'));

for(const marker of [
 "androiddb_v0_037_reseller_admin_reporting","androiddb_v0_038_partner_admin_reporting",
 "038_partner_admin_reporting.sql","pg_dump","pg_restore --list",
 "androiddb_v0_partner_register_client","androiddb_v0_admin_partner_registration_review",
 "api.androiddb_v0_partner_context(text)","8789","stardesk-custom-v0-api"
]){
  assert.ok(src.installer.includes(marker),"038 installer marker missing "+marker);
}
assert.ok(!/sv (?:up|down|restart) postgres/.test(src.installer),"installer must not control PostgreSQL");
assert.ok(!src.installer.includes("ani_games_ready_stage"),"installer must not point to legacy DB");
console.log("PASS: Partner/Admin inline JavaScript, DB/API route contracts, first-five commission guards, RLS, XLSX, APK metadata and Termux 038 safety contracts.");
