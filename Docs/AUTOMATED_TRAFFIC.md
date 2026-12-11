# Automated traffic in DeviceLab: what is allowed, what needs permission, what is left out

This page explains, in plain words, how DeviceLab decides what automated traffic it sends, and why.
It is not legal advice. Laws differ by country; if a site is not yours, ask its owner in writing.

## 1. Seven things that sound alike but are not

| Capability | What it means | Decision |
|---|---|---|
| Realistic mobile-device emulation | Screen size, pixel ratio, user agent, language, time zone, test location, touch, per-device storage | **Built.** Normal developer tooling (Chrome DevTools, Playwright and Safari all do it). Shown as emulation, never as a real phone. |
| Browser compatibility testing | Load a page on five profiles, compare screenshots, errors, speed | **Built.** Automated, so only on authorized domains, at a polite pace. |
| Automated interaction testing | Scripts or Claude click, type, submit forms | **Built, with authorization.** Only on domains you own or may test. Real OS-level touches on a real Android phone through Appium. |
| Privacy-preserving configuration | Separate storage per device, proxies you own, no third-party analytics in the app, Global Privacy Control | **Built.** These protect *you*; they do not misstate who is visiting. |
| Authorized website testing | Testing a site whose owner agreed | **Built, two levels:** *declared* (you tick "I own it / have permission") and *verified* (the site proves it, see 3). |
| Automated traffic identification | Telling the site "this is a test" | **Built.** Tagged user agent everywhere; on owner-verified sites, the `X-DeviceLab-Test` header instead. |
| Circumventing third-party anti-bot protection | Hiding automation, faking fingerprints, solving CAPTCHAs, rotating identities to dodge limits | **Not built.** See 5 for why, and the legitimate alternative. |

## 2. Ways to have permission

| Model | How DeviceLab supports it |
|---|---|
| A site you own | Add it in Privacy → Authorized domains, then **Verify** it (3). |
| Written permission from the owner | Add the domain ("declared"). Keep the permission yourself; DeviceLab cannot read it. Better: ask the owner to publish the verification file, then it is "verified". |
| A test or staging copy (staging.example.com, a laptop server) | Authorize that host. Local addresses (192.168.x.x, *.local, localhost) can be verified over http with a port. |
| Sites that invite automated testing | Use their stated terms. If they publish a DeviceLab policy file, DeviceLab follows it. |
| Official APIs and test integrations | Use those instead of the website when one exists (for example a store's sandbox API, or a device cloud's own Appium service, which DeviceLab can link to). |

## 3. Can a site owner allow realistic test traffic without affecting normal visitors? Yes.

DeviceLab now has a complete owner flow (Privacy → Authorized domains → tap a domain):

1. **Prove the site is yours.** DeviceLab makes a random token. You put it at
   `https://your-site/.well-known/devicelab-verification.txt` as the line `devicelab-verification=<token>`.
   Only someone who can change the site can do that. This is the same idea search engines and
   certificate authorities use. It lasts 30 days, then you check again.
2. **Publish a test policy** (optional) at `https://your-site/.well-known/devicelab-policy.json`:

   ```json
   {
     "allow_realistic_user_agent": true,
     "max_requests_per_minute": 30,
     "allowed_third_party_hosts": ["cdn.your-site-assets.net"],
     "contact": "qa@your-site.example"
   }
   ```
3. **Switch on owner-approved test mode.** While it is on, and only on that site:
   - pages are loaded with the device's own user agent (no DeviceLab tag), if the policy allows it;
   - every page load, and the page's own `fetch` / `XMLHttpRequest` calls to its own site, carry
     `X-DeviceLab-Test: owner-authorized`, so the owner can still filter test traffic out of analytics;
   - an optional header of your choice (for example for a firewall rule) is added, stored encrypted,
     sent only to that site, never shown to Claude, and removed if a redirect leaves the site;
   - requests from those pages to **other** sites are blocked, so no third party (ad networks,
     analytics, someone else's bot detection) ever receives untagged traffic;
   - automated loads keep to the owner's `max_requests_per_minute`.

   Every other site still gets the tagged user agent. Normal visitors are not affected at all,
   because nothing changes on the server for them.

**If your site is behind a bot-protection service**, the owner (not DeviceLab) adds an allow rule:
- Cloudflare *Super Bot Fight Mode* (Pro and above) can be skipped by a WAF custom rule with the Skip
  action, matching your header, IP or user agent. The free *Bot Fight Mode* cannot be skipped by custom
  rules; switch it off for the staging host or test from an allowed network.
- Most other services (AWS WAF, Akamai, Fastly) have equivalent allow lists.
- Coming standard: *Web Bot Auth* (IETF draft), where a bot signs its requests (RFC 9421 HTTP Message
  Signatures) and publishes its public key, so a site can recognise it cryptographically. It proves who
  sent a request, not that the site agreed; DeviceLab may adopt it once it is final.

## 4. What can be reproduced, and what needs real hardware

| Signal | Built-in browser (WebKit on the iPhone) | Real Chrome (WebDriver) | Real Android phone (Appium) |
|---|---|---|---|
| Screen size, pixel ratio in scripts | Yes | Yes | Real |
| Pixel density in style sheets | No (iPhone's own) | Yes | Real |
| User agent | Yes (tagged) | Yes, with `navigator.webdriver` kept true | Real Chrome UA |
| Browser engine | Always WebKit | Real Blink | Real Blink, real apps |
| Language, Accept-Language | Yes (page loads, fetch, XHR) | Yes | Yes (set on the phone) |
| Time zone | Yes in scripts | Yes | Phone setting (not changed by Appium) |
| Location | Test location in scripts | Yes | Mock GPS, read back from Android |
| Cookies, storage per device | Yes, isolated | Yes | Real app data |
| Network route / IP | Only through a proxy you own | Host's network | Phone's network |
| Touch events (`isTrusted`) | Real only when you touch the screen | Synthetic (CDP) | Real OS-level input |
| Sensors, camera, push, app stores, native apps | No | No | Yes |

Anything marked "No" is reported as a **PLATFORM LIMITATION** in the app and in the QA report, never
faked. For genuine hardware behaviour, link an Android phone or emulator (Docs/DEVICE_HOST.md).

## 5. Privacy is not deception

| Privacy (built) | Deception (not built) |
|---|---|
| Separate storage per device; delete it any time | Making automated traffic look like separate real people to a site that did not agree |
| A proxy you own, so your home IP is not exposed | Rotating proxies or identities to get around rate limits or bans |
| Global Privacy Control (`Sec-GPC: 1`): a legal opt-out signal under California and Colorado rules | Hiding `navigator.webdriver` or other automation signals from third-party bot detection |
| No analytics in the app; encrypted data; audit log | Spoofing canvas/WebGL/audio fingerprints to defeat bot detection |
| Claude never sees passwords, tokens or owner headers | Solving or outsourcing CAPTCHAs; creating accounts on other people's services by script |

**Legitimate alternative for every item on the right:** get the owner's permission and use section 3
(owner verification, policy, allow rule), use the site's official API, or test a staging copy you control.
Testing your own bot protection is done by turning it off or allow-listing your test traffic on your
own site, not by defeating someone else's.

## 6. Legal and platform evidence (summary)

- **US, Computer Fraud and Abuse Act.** *Van Buren v. United States* (2021) reads "without
  authorization" as a gates-up-or-down question. In *hiQ v. LinkedIn* the Ninth Circuit (2022) said
  scraping public pages is likely not "without authorization", but the case ended in December 2022
  with a judgment and permanent injunction against hiQ, largely on contract (user agreement) grounds.
  So: public does not mean free of rules; terms of service, contracts and anti-circumvention still matter.
- **UK** Computer Misuse Act 1990, **EU** Directive 2013/40/EU, **India** IT Act 2000 s.43/66: each
  makes unauthorized access an offence or civil wrong; details differ. Permission from the owner is the
  safe basis everywhere.
- **Privacy laws** recognise Global Privacy Control as an opt-out signal (California CCPA regulations,
  Colorado and others), which is why DeviceLab offers it.
- **Apple App Store Review Guideline 2.5.6:** apps that browse the web must use WebKit; DeviceLab's
  built-in browser does. Real Chrome and Android run on other machines and are reached over the network.
- **Not every automated request is prohibited**: search engines, uptime monitors, accessibility checkers
  and test tools are normal. What decides is permission, honesty about what the traffic is, and load.

## 7. The decision

DeviceLab builds everything on the left of section 5 and everything in sections 2 to 4, and leaves out
only the mechanisms whose purpose is to defeat third-party security controls. Where realism needs the
site's agreement, the owner can give it in a way the app can check (verification file + policy), and
then DeviceLab sends the realistic profile to that site only, labelled with a header, with third parties
blocked and the owner's rate limit kept.

## Sources

- IETF Web Bot Auth, HTTP Message Signatures for automated traffic: https://datatracker.ietf.org/doc/html/draft-ietf-webbotauth-httpsig-protocol
- Cloudflare WAF custom rules, Skip options: https://developers.cloudflare.com/waf/custom-rules/skip/options/
- Cloudflare Super Bot Fight Mode: https://developers.cloudflare.com/bots/get-started/super-bot-fight-mode/
- Cloudflare Bot Fight Mode: https://developers.cloudflare.com/bots/get-started/bot-fight-mode/
- Cloudflare bot false positives: https://developers.cloudflare.com/bots/troubleshooting/false-positives/
- W3C Global Privacy Control: https://www.w3.org/TR/2025/WD-gpc-20250916/
- MDN Sec-GPC: https://developer.mozilla.org/docs/Web/HTTP/Headers/Sec-GPC
- MDN navigator.globalPrivacyControl: https://developer.mozilla.org/en-US/docs/Web/API/Navigator/globalPrivacyControl
- hiQ Labs v. LinkedIn: https://en.wikipedia.org/wiki/HiQ_Labs_v._LinkedIn
- Proskauer on the hiQ settlement: https://newmedialaw.proskauer.com/2022/12/08/hiq-and-linkedin-reach-proposed-settlement-in-landmark-scraping-case/
- Goodwin on the Ninth Circuit ruling: https://www.goodwinlaw.com/en/insights/publications/2022/04/04_20-ninth-circuit-limits
- Morgan Lewis on the outcome: https://www.morganlewis.com/blogs/sourcingatmorganlewis/2022/12/linkedin-v-hiq-landmark-data-scraPing-suit-provides-guidance-to-data-scrapers-and-web-operators
