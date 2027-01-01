#!/usr/bin/env node
// asc.mjs (app-store-release 2027-01-01): App Store Connect steps after an upload.
// Canonical copy: the app-store-release skill's scripts/asc.mjs. Don't edit an installed copy; change the canonical
// one and run the skill's update on every app. Per-app values come from scripts/release.json. The API key comes
// from the environment (ASC_KEY_ID, ASC_ISSUER_ID, ASC_PRIVATE_KEY), which `opr` fills from the app's env.op.
//
// DRAFT, UNTESTED AS ASSEMBLED. Every API call below is copied from a working copy:
//   siren  (c361ccb, 2026-12-30): check, platforms, tester emails off, External group and Beta App Review, listing
//   argo   (fa288a1, 2026-12-30): the pending-version guard (exit 4), Watch screenshots, marketing URL
//   ithaca (7686cdc, 2026-12-30): marketing URL across several platforms
// New glue: release.json, the key from the environment, and the guard applied per platform.
//
//   asc.mjs check
//     Looks the app up by bundle ID and says whether the record exists. Exits 1 when it doesn't.
//   asc.mjs testflight <build> <what-to-test.txt>
//     For each platform: waits for the build to finish processing (turning tester emails off for it when
//     quietTesters is set), sets "What to Test", and makes sure the internal group exists with every build. The build
//     also goes to the external group, if the app has one, and into Beta App Review.
//   asc.mjs release <version> <build> <whats-new.txt>
//     For each platform: finds or creates the version, attaches the build, sets What's New, the marketing URL and (iOS)
//     the description and keywords from docs/app-store/ when they're there, adds the Watch screenshots when
//     docs/app-store/screenshots/watch/ exists, and submits for review, released automatically on approval.
//     Exit 3: the first version only gets its build; it goes in from the version page with the in-app purchases.
//     Exit 4: another version for a platform isn't out yet, so App Store Connect won't take a new one (it answers 409);
//     the command to run later is printed. Other platforms still go in.
//
// Env: ASC_PLATFORMS=TV_OS (comma-separated) overrides release.json's platforms, for deploy.sh --tv.
import fs from "node:fs";
import crypto from "node:crypto";
import path from "node:path";

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");

function fail(message) {
  console.error(`asc: ${message}`);
  process.exit(1);
}

const configPath = path.join(root, "scripts/release.json");
const config = fs.existsSync(configPath) ? JSON.parse(fs.readFileSync(configPath, "utf8")) : fail("scripts/release.json not found");
const BUNDLE_ID = config.bundleId ?? fail("release.json has no bundleId");
const GROUP = config.internalGroup ?? "Inceptyon";
const EXTERNAL = config.externalGroup ?? "External";
const MARKETING_URL = config.marketingUrl;
const QUIET = config.quietTesters === true;
const PLATFORMS = (process.env.ASC_PLATFORMS ?? (config.platforms ?? ["IOS"]).join(",")).split(",");

const need = (name) => process.env[name] || fail(`${name} isn't set. Run through opr, which reads env.op: opr node scripts/asc.mjs ...`);
const keyID = need("ASC_KEY_ID");
const issuer = need("ASC_ISSUER_ID");
const key = need("ASC_PRIVATE_KEY");

function token() {
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const now = Math.floor(Date.now() / 1000);
  const head = b64({ alg: "ES256", kid: keyID, typ: "JWT" });
  const body = b64({ iss: issuer, iat: now, exp: now + 1100, aud: "appstoreconnect-v1" });
  const sig = crypto.sign("sha256", Buffer.from(`${head}.${body}`), { key, dsaEncoding: "ieee-p1363" }).toString("base64url");
  return `${head}.${body}.${sig}`;
}

async function api(method, route, data) {
  const r = await fetch(`https://api.appstoreconnect.apple.com/${route}`, {
    method,
    headers: { authorization: `Bearer ${token()}`, "content-type": "application/json" },
    body: data ? JSON.stringify({ data }) : undefined,
  });
  const text = await r.text();
  const json = text ? JSON.parse(text) : {};
  if (!r.ok) throw new Error(`${method} ${route}: ${r.status} ${json.errors?.map((e) => e.detail ?? e.title).join("; ")}`);
  return json;
}

const findApp = async () => (await api("GET", `v1/apps?filter[bundleId]=${BUNDLE_ID}`)).data[0];
const missing = `no App Store Connect app for ${BUNDLE_ID}. Create it first: Apps > + > New App, platforms ${PLATFORMS.join(" and ")}, bundle ID ${BUNDLE_ID}.`;
const notes = (file) => fs.readFileSync(file, "utf8").trim().slice(0, 4000);

// The iOS listing text kept in docs/app-store/. It can only change along with a new version.
function listing() {
  const files = { description: "description.txt", keywords: "keywords.txt" };
  const found = Object.entries(files).map(([field, file]) => [field, path.join(root, "docs/app-store", file)]).filter(([, file]) => fs.existsSync(file));
  return Object.fromEntries(found.map(([field, file]) => [field, fs.readFileSync(file, "utf8").trim()]));
}

// Testers aren't emailed about new builds: each one is set not to notify as soon as it appears,
// before processing makes it available.
async function quiet(b) {
  const detail = (await api("GET", `v1/builds/${b.id}/buildBetaDetail`)).data;
  if (detail.attributes.autoNotifyEnabled === false) return;
  await api("PATCH", `v1/buildBetaDetails/${detail.id}`, { type: "buildBetaDetails", id: detail.id, attributes: { autoNotifyEnabled: false } });
}

// Processing usually takes 5 to 30 minutes. Platforms share a build number, so filter by platform too.
async function processed(app, build, platform) {
  let quieted = !QUIET;
  for (let i = 0; i < 90; i++) {
    const b = (await api("GET", `v1/builds?filter[app]=${app.id}&filter[version]=${build}&filter[preReleaseVersion.platform]=${platform}&limit=1`)).data[0];
    if (b && !quieted) {
      await quiet(b);
      quieted = true;
    }
    const state = b?.attributes.processingState;
    if (state === "VALID") return b;
    if (state && state !== "PROCESSING") fail(`${platform} build ${build} is ${state}`);
    if (i % 5 === 0) console.log(`asc: ${platform} build ${build} ${b ? "is processing" : "hasn't appeared yet"}...`);
    await new Promise((r) => setTimeout(r, 20000));
  }
  fail(`${platform} build ${build} still not processed after 30 minutes; run this step again later`);
}

async function check() {
  const app = await findApp();
  if (!app) fail(missing);
  console.log(`asc: found "${app.attributes.name}" (${BUNDLE_ID}), app ${app.id}`);
}

async function testflight(build, file) {
  const app = (await findApp()) ?? fail(missing);
  const whatsNew = notes(file);
  for (const platform of PLATFORMS) {
    const b = await processed(app, build, platform);
    const loc = (await api("GET", `v1/builds/${b.id}/betaBuildLocalizations`)).data.find((l) => l.attributes.locale === "en-US");
    if (loc) await api("PATCH", `v1/betaBuildLocalizations/${loc.id}`, { type: "betaBuildLocalizations", id: loc.id, attributes: { whatsNew } });
    else await api("POST", "v1/betaBuildLocalizations", { type: "betaBuildLocalizations", attributes: { locale: "en-US", whatsNew },
      relationships: { build: { data: { type: "builds", id: b.id } } } });
    console.log(`asc: What to Test set on ${platform} build ${build}`);
  }

  let group = (await api("GET", `v1/betaGroups?filter[app]=${app.id}&filter[name]=${GROUP}`)).data[0];
  group ??= (await api("POST", "v1/betaGroups", { type: "betaGroups", attributes: { name: GROUP, isInternalGroup: true, hasAccessToAllBuilds: true },
    relationships: { app: { data: { type: "apps", id: app.id } } } })).data;
  const testers = (await api("GET", `v1/betaGroups/${group.id}/betaTesters?limit=100`)).data;
  console.log(`asc: internal group "${GROUP}" has ${testers.length} tester${testers.length === 1 ? "" : "s"}, and gets every build`);
  if (!testers.length) console.log("asc: add App Store Connect users to it in TestFlight to get the build on their devices");

  // External testers get a build once Beta App Review passes it. A failure here only warns: the build is already up.
  const external = (await api("GET", `v1/betaGroups?filter[app]=${app.id}&filter[name]=${EXTERNAL}`)).data[0];
  if (!external) return console.log(`asc: no "${EXTERNAL}" group, so no external testing`);
  for (const platform of PLATFORMS) {
    try {
      const b = await processed(app, build, platform);
      await api("POST", `v1/betaGroups/${external.id}/relationships/builds`, [{ type: "builds", id: b.id }]);
      const state = (await api("GET", `v1/builds/${b.id}/buildBetaDetail`)).data.attributes.externalBuildState;
      if (state === "READY_FOR_BETA_SUBMISSION")
        await api("POST", "v1/betaAppReviewSubmissions", { type: "betaAppReviewSubmissions", relationships: { build: { data: { type: "builds", id: b.id } } } });
      const now = (await api("GET", `v1/builds/${b.id}/buildBetaDetail`)).data.attributes.externalBuildState;
      console.log(`asc: ${platform} build ${build} added to "${EXTERNAL}" (${now})`);
    } catch (e) {
      console.log(`asc: ⚠ ${platform} build ${build} not sent to "${EXTERNAL}": ${e.message}`);
    }
  }
}

// The Watch app's screenshots, which review requires: into the app's asset library, then onto the version. What an
// earlier try already did is kept. A picture is known by its name, so a changed one needs a new name.
async function watchScreenshots(app, loc, dir) {
  const group = "WATCH_ULTRA_PROFILE";
  const files = fs.readdirSync(dir).filter((f) => f.endsWith(".png")).sort();
  const placed = await api("GET", `v1/appStoreVersionLocalizations/${loc.id}/placements?filter[placementGroup]=${group}&include=image&limit=50`);
  const names = new Map((placed.included ?? []).map((i) => [i.id, i.attributes.fileName]));
  const placements = new Map(placed.data.map((p) => [names.get(p.relationships.image?.data?.id), p.id]));
  const absent = files.filter((f) => !placements.has(`watch-${f}`));
  if (!absent.length) return;

  const library = (await api("GET", `v1/apps/${app.id}/assetLibrary`)).data;
  const known = (await api("GET", `v1/appAssetLibraries/${library.id}/images?filter[state]=PREPARE_FOR_SUBMISSION,APPROVED&limit=200`)).data;
  for (const file of absent) {
    const fileName = `watch-${file}`;
    const image = known.find((i) => i.attributes.fileName === fileName) ?? (await uploadImage(library, fileName, fs.readFileSync(path.join(dir, file))));
    const p = (await api("POST", "v1/appAssetLibraryPlacements", { type: "appAssetLibraryPlacements", attributes: { placementType: "APP_SCREENSHOT", placementGroup: group },
      relationships: { image: { data: { type: "appAssetLibraryImages", id: image.id } }, appStoreVersionLocalization: { data: { type: "appStoreVersionLocalizations", id: loc.id } } } })).data;
    placements.set(fileName, p.id);
  }
  await api("POST", "v1/appAssetLibraryPlacementOrderingRequests", { type: "appAssetLibraryPlacementOrderingRequests", attributes: { placementGroup: group },
    relationships: { orderedPlacements: { data: [...placements].sort(([a], [b]) => (a < b ? -1 : 1)).map(([, id]) => ({ type: "appAssetLibraryPlacements", id })) },
      appStoreVersionLocalization: { data: { type: "appStoreVersionLocalizations", id: loc.id } } } });
  console.log(`asc: ${absent.length} Watch screenshots added`);
}

async function uploadImage(library, fileName, bytes) {
  const image = (await api("POST", "v1/appAssetLibraryImages", { type: "appAssetLibraryImages",
    attributes: { fileName, fileSize: bytes.length, category: "APP_SCREENSHOTS_AND_PREVIEWS", referenceName: fileName },
    relationships: { assetLibrary: { data: { type: "appAssetLibraries", id: library.id } } } })).data;
  for (const op of image.attributes.uploadOperations) {
    const r = await fetch(op.url, { method: op.method, headers: Object.fromEntries(op.requestHeaders.map((h) => [h.name, h.value])),
      body: bytes.subarray(op.offset, op.offset + op.length) });
    if (!r.ok) fail(`uploading ${fileName}: ${r.status}`);
  }
  await api("PATCH", `v1/appAssetLibraryImages/${image.id}`, { type: "appAssetLibraryImages", id: image.id, attributes: { uploaded: true } });
  for (let i = 0; i < 60; i++) {
    const { state, stateDetails } = (await api("GET", `v1/appAssetLibraryImages/${image.id}`)).data.attributes;
    if (state === "PREPARE_FOR_SUBMISSION" || state === "APPROVED") return image;
    if (state === "FAILED") fail(`${fileName}: ${JSON.stringify(stateDetails)}`);
    await new Promise((r) => setTimeout(r, 5000));
  }
  fail(`${fileName} still not processed after 5 minutes; run this step again later`);
}

// Versions past review and release; any other version holds up a new one for its platform.
const OUT = ["READY_FOR_SALE", "READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION", "REMOVED_FROM_SALE", "DEVELOPER_REMOVED_FROM_SALE"];

async function release(version, build, file) {
  const app = (await findApp()) ?? fail(missing);
  const whatsNew = notes(file);
  const watchDir = path.join(root, "docs/app-store/screenshots/watch");
  let first = false;
  let held = false;
  for (const platform of PLATFORMS) {
    const b = await processed(app, build, platform);
    const versions = (await api("GET", `v1/apps/${app.id}/appStoreVersions?filter[platform]=${platform}&limit=50`)).data;
    let v = versions.find((x) => x.attributes.versionString === version);

    // Creating a version while another one isn't out gets a 409 (argo 2026-11-26: 1.0 waiting for review; ithaca
    // 2026-11-23: tvOS 1.0 never submitted). Stop this platform with the command for later.
    const pending = !v && versions.find((x) => !OUT.includes(x.attributes.appStoreState));
    if (pending) {
      const other = pending.attributes.versionString;
      console.log(`asc: ${platform} ${other} is ${pending.attributes.appStoreState.toLowerCase().replaceAll("_", " ")}, and App Store Connect takes one version at a time.`);
      if (pending.attributes.appStoreState === "PREPARE_FOR_SUBMISSION")
        console.log(`asc: ${other} was never submitted. On its version page, change the number to ${version}, pick build ${build} and submit it there.`);
      else console.log(`asc: build ${build} is uploaded and on TestFlight. Once ${other} is out, submit ${version} with:`);
      console.log(`asc:   ASC_PLATFORMS=${platform} opr node scripts/asc.mjs release ${version} ${build} ${file}`);
      held = true;
      continue;
    }

    v ??= (await api("POST", "v1/appStoreVersions", { type: "appStoreVersions", attributes: { platform, versionString: version, releaseType: "AFTER_APPROVAL" },
      relationships: { app: { data: { type: "apps", id: app.id } } } })).data;
    await api("PATCH", `v1/appStoreVersions/${v.id}/relationships/build`, { type: "builds", id: b.id });
    console.log(`asc: ${platform} ${version} uses build ${build}`);

    // The first version has no What's New, and its in-app purchases go with it from the version page.
    if (!versions.some((x) => x.id !== v.id)) {
      first = true;
      continue;
    }
    const loc = (await api("GET", `v1/appStoreVersions/${v.id}/appStoreVersionLocalizations`)).data.find((l) => l.attributes.locale === "en-US");
    await api("PATCH", `v1/appStoreVersionLocalizations/${loc.id}`, { type: "appStoreVersionLocalizations", id: loc.id,
      attributes: { whatsNew, ...(MARKETING_URL ? { marketingUrl: MARKETING_URL } : {}), ...(platform === "IOS" ? listing() : {}) } });
    await api("PATCH", `v1/appStoreVersions/${v.id}`, { type: "appStoreVersions", id: v.id, attributes: { releaseType: "AFTER_APPROVAL" } });
    console.log(`asc: ${platform} What's New${MARKETING_URL ? " and marketing URL" : ""} set`);
    if (platform === "IOS" && fs.existsSync(watchDir)) await watchScreenshots(app, loc, watchDir);

    const open = (await api("GET", `v1/reviewSubmissions?filter[app]=${app.id}&filter[platform]=${platform}&filter[state]=READY_FOR_REVIEW`)).data[0];
    const sub = open ?? (await api("POST", "v1/reviewSubmissions", { type: "reviewSubmissions", attributes: { platform },
      relationships: { app: { data: { type: "apps", id: app.id } } } })).data;
    const items = (await api("GET", `v1/reviewSubmissions/${sub.id}/items?include=appStoreVersion`)).data;
    if (!items.some((i) => i.relationships?.appStoreVersion?.data?.id === v.id))
      await api("POST", "v1/reviewSubmissionItems", { type: "reviewSubmissionItems",
        relationships: { reviewSubmission: { data: { type: "reviewSubmissions", id: sub.id } }, appStoreVersion: { data: { type: "appStoreVersions", id: v.id } } } });
    await api("PATCH", `v1/reviewSubmissions/${sub.id}`, { type: "reviewSubmissions", id: sub.id, attributes: { submitted: true } });
    console.log(`asc: ${platform} ${version} (${build}) submitted for review; it releases on approval`);
  }
  if (held) process.exit(4);
  if (first) {
    console.log(`asc: ${version} is the first version. Submit it from App Store Connect, with the in-app purchases added on the version page.`);
    process.exit(3);
  }
}

const [cmd, ...args] = process.argv.slice(2);
if (cmd === "check" && args.length === 0) await check();
else if (cmd === "testflight" && args.length === 2) await testflight(...args);
else if (cmd === "release" && args.length === 3) await release(...args);
else fail("usage: asc.mjs check | testflight <build> <what-to-test.txt> | release <version> <build> <whats-new.txt>");
