# Rally on iPhone

## First launch

1. Search for **Rally** on your iPhone and open it. If iOS displays **Untrusted Developer**, go to **Settings → General → VPN & Device Management**. Under **Developer App**, verify the account is the one you selected in Xcode before trusting it. Follow any restart instructions.
2. In Rally, tap the wallet icon at the top left of Home. Add your accounts and cards using nicknames and last four digits. Enter only your own UPI IDs in account settings. The app uses those to recognize transfers to yourself.
3. Open **Shortcuts** and search for **Record Bank Alert** when adding an action. This action imports into your real local wallet, even when the sample wallet is open.

## Test without making a purchase

Use this fictional alert as a single line. The reference number lets you check whether two sources count as one purchase.

    WalletTest INR 123.45 spent on Credit Card XX1234 at Blinkit Ref 765432198765

### SMS

1. In **Shortcuts → Automation**, tap **+** or **New Automation**. Choose **Message**, leave **Sender** empty for the test, and set **Message Contains** to `WalletTest` as one word. If you already created the trigger, open that shortcut.
2. On iOS 27 leave **Confirm Before Run** off. “Does nothing” means the trigger needs an action. Close the trigger settings to return to the shortcut editor. If you see a summary, tap **Edit**. Use **Add Action** or the action search field. You can ignore the Play button.
3. Search for **Record Bank Alert** under **Rally** and tap it. In **Alert text**, insert the incoming **Message** or **Shortcut Input** variable, tap it and choose **Content**. Expand the action if necessary and set **Source** to **SMS**. Save.
4. Have a trusted person or a second phone send the test line to your iPhone by SMS. Start with the phone unlocked so you can respond to any permission prompts. Check **Activity** for one ₹123.45 Blinkit purchase in Groceries. Open it and check **Added via** for SMS.

### Gmail through Apple Mail

1. Open Apple Mail and check that you can see your Gmail inbox. If missing, go to **Settings → Apps → Mail → Mail Accounts → Add Account → Google**, sign in there, and enable Mail. You can continue using the Gmail app.
2. In **Shortcuts → Automation → + → Email**, choose the Gmail account and set **Subject Contains** to `WalletTest`. Keep the test narrowly filtered. All selected conditions have to match.
3. Leave **Confirm Before Run** off. Return to the shortcut editor and add **Record Bank Alert**. Set **Alert text** to the incoming email’s **Content** or **Body** using the input variable. Set **Source** to **Email** and save.
4. Receive a new email from another account with subject `WalletTest` and the same test line as its entire body. Wait for it to arrive in Apple Mail. Check **Activity** for a single purchase with **Added via** showing both SMS and Email. If only testing email, expect Email alone.

## Switch to bank alerts

- Remove the temporary test automations and delete only the fictional Blinkit entry via **Activity → transaction → Delete entry**.
- Recreate the Message automation with your actual bank sender if selectable, or a specific payment phrase copied from one of its completed transaction alerts. Use distinct filters for different message formats. Avoid broad filters such as “INR” that catch unrelated messages and OTPs.
- Recreate the Email automation with your Gmail account, the bank’s actual alert sender address, and a consistent subject phrase if available. Gmail app notifications alone do not supply the message body.
- Check the next normal transaction with the iPhone locked. Confirm the amount, merchant, account and source afterward. An unknown UPI payee can be logged as Uncategorized. Saving a category for its exact UPI ID lets the next matching payment use it.
- Under **Home → + → Review & reconcile**, check **Last successful import** for each source, **Unconfirmed alerts** for rejected formats, and any held duplicates. A missing reference or a different reference in each channel can prevent an automatic match. Alerts that never reach Shortcuts leave no trace. Compare against a statement before relying on totals.

## Keep the free build running

[Apple’s free Personal Team profiles](https://developer.apple.com/help/account/basics/about-your-developer-account/) expire seven days after issuance. Keep Developer Mode enabled and refresh the build before expiry. A disabled or expired app can miss alerts. Check the new profile expiry when refreshing.

Back up via **Home → + → Settings → Save full backup**. Keep the unencrypted file private. Keep the same Personal Team and bundle identifier and leave the existing app installed. With your iPhone connected and unlocked, open **Rally.xcodeproj**, select the **Rally** scheme and your iPhone, then choose **Product → Run**.

### USB option if Xcode gets stuck preparing the iPhone

This Mac also has `ios-deploy`. Connect only the intended iPhone by USB and unlock it. In Terminal, open the project folder containing `Rally.xcodeproj`. Use Xcode to build for a physical iPhone without attaching the debugger. The extra provisioning flag lets Xcode request a fresh profile when needed.

```sh
build_dir=$(mktemp -d /private/tmp/RallyUSB.XXXXXX) &&
xcodebuild -project Rally.xcodeproj -scheme Rally -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath "$build_dir" \
  -allowProvisioningUpdates -quiet build &&
app="$build_dir/Build/Products/Debug-iphoneos/Rally.app" &&
codesign --verify --deep --strict "$app" &&
security cms -D -i "$app/embedded.mobileprovision" | plutil -extract ExpirationDate raw -o - -
```

Only continue if the build succeeded and the displayed expiry date covers the period you need. Xcode may reuse an existing valid profile. If the date has not advanced, the signing period has not been extended. Check **Signing & Capabilities** for provisioning issues. To install in the same Terminal session, run

```sh
ios-deploy --no-wifi --timeout 60 --bundle "$app"
```

Wait for **InstallComplete**, open Rally, check the existing ledger and verify both Shortcuts automations still point to **Record Bank Alert**.

Apple documents [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device/), [Mail account setup](https://support.apple.com/en-in/102619), [Message and Email triggers](https://support.apple.com/guide/shortcuts/communication-triggers-apdd711f9dff/ios), and [iOS 27 shortcut automations](https://support.apple.com/en-om/guide/shortcuts/apdfbdbd7123/10.0/ios/27).
