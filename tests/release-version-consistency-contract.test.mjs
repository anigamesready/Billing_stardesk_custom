import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL("../" + path, import.meta.url), "utf8");

const apps = [
  { name:"Admin", gradle:"admin-androiddb-v0/app/build.gradle", manifest:"admin-androiddb-v0/app/src/main/AndroidManifest.xml", native:"admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/MainActivity.java", versionCode:30, versionName:"0.5.7-remote-wol-owner-preview", label:"Ani Games Admin Coin + Owner Pro 0.5.7 SAFE-TEST" },
  { name:"Remote Play", gradle:"android-client/app/build.gradle", manifest:"android-client/app/src/main/AndroidManifest.xml", native:"android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java", versionCode:38, versionName:"1.0.1-remote-wol-multipc-preview", label:"Ani Games Ready Remote 1.0.1 Multi-PC WoL SAFE-TEST" },
  { name:"Partner", gradle:"reseller-android/app/build.gradle", manifest:"reseller-android/app/src/main/AndroidManifest.xml", native:"reseller-android/app/src/main/java/com/anigamesready/reseller/MainActivity.java", versionCode:8, versionName:"0.2.7-partner-5topup-direct-pinned-preview", label:"Ani Games Ready Partner 0.2.7 5-TopUp Cap SAFE-TEST" },
  { name:"Owner Pro", gradle:"owner-android/app/build.gradle", manifest:"owner-android/app/src/main/AndroidManifest.xml", native:"owner-android/app/src/main/java/com/anigamesready/owner/MainActivity.java", versionCode:4, versionName:"0.1.3-owner-pro-pinned-preview", label:"Ani Games Ready Owner 0.1.3 Owner Pro SAFE-TEST" }
];

for (const app of apps) {
  test(app.name + " Gradle, native bridge and manifest versions agree", () => {
    const gradle=read(app.gradle), manifest=read(app.manifest), native=read(app.native);
    assert.ok(gradle.includes("versionCode "+app.versionCode), app.name+" versionCode");
    assert.ok(gradle.includes('versionName "'+app.versionName+'"'), app.name+" versionName");
    assert.ok(manifest.includes(app.label), app.name+" manifest");
    assert.ok(native.includes(app.versionName), app.name+" native bridge");
  });
}

test("Partner debug package remains separate and visibly marked SAFE-TEST", () => {
  const gradle=read("reseller-android/app/build.gradle");
  assert.ok(gradle.includes('applicationIdSuffix ".optimization"'));
  assert.ok(gradle.includes('versionNameSuffix "-SAFE-TEST"'));
});

test("WoL Relay reports its Gradle candidate version consistently", () => {
  const gradle=read("wol-relay-android/app/build.gradle");
  const manifest=read("wol-relay-android/app/src/main/AndroidManifest.xml");
  const main=read("wol-relay-android/app/src/main/java/com/anigamesready/wolrelay/MainActivity.java");
  const service=read("wol-relay-android/app/src/main/java/com/anigamesready/wolrelay/RelayService.java");
  const transport=read("wol-relay-android/app/src/main/java/com/anigamesready/wolrelay/GatewayTransport.java");
  const version="1.0.1-stardesk-multirelay-preview";
  assert.ok(gradle.includes('versionName "'+version+'"'));
  assert.ok(manifest.includes("Ani Games Ready WoL Relay 1.0.1 SAFE-TEST"));
  assert.ok(main.includes('"'+version+'"'));
  assert.ok(service.includes('"'+version+'"'));
  assert.ok(transport.includes("Ani-WoL-Relay/1.0.1"));
  assert.ok(manifest.includes('android:icon="@drawable/ic_wol_relay"'));
  const icon = read("wol-relay-android/app/src/main/res/drawable/ic_wol_relay.xml");
  assert.ok(icon.includes("<vector"));
  assert.ok(icon.includes("53D9F5"));
});

test("Windows Agent Service, Tray, status model, worker and installer agree on 0.3.4", () => {
  const service=read("win-agent/Agent.Service/Agent.Service.csproj");
  const tray=read("win-agent/Agent.Tray/Agent.Tray.csproj");
  const shared=read("win-agent/Agent.Shared/AgentContracts.cs");
  const worker=read("win-agent/Agent.Service/AgentWorker.cs");
  const installer=read("win-agent/installer/AniGamesReady-StarDesk-Agent.iss");
  assert.ok(service.includes("<Version>0.3.4</Version>"));
  assert.ok(tray.includes("<Version>0.3.4</Version>"));
  assert.ok(shared.includes('AgentVersion { get; set; } = "0.3.4"'));
  assert.ok(worker.includes('private const string Version = "0.3.4"'));
  assert.ok(installer.includes('#define AppVersion "0.3.4"'));
});
