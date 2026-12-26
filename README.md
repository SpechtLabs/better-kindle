<p align="center">
  <img src="docs/screenshots/icon.png" width="112" alt="Shelfmark app icon">
</p>

<h1 align="center">Shelfmark</h1>

<p align="center">
  A tidy home for your Kindle library on iPhone and iPad.<br>
  Sort books, articles, papers and PDFs into collections, and give every document a proper cover.
</p>

<p align="center">
  <a href="https://github.com/SpechtLabs/shelfmark/actions/workflows/ci.yml"><img src="https://github.com/SpechtLabs/shelfmark/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/iOS%20and%20iPadOS-26%2B-black" alt="iOS and iPadOS 26 or later">
  <img src="https://img.shields.io/badge/Swift-6-orange" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-blue" alt="Apache 2.0 license"></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/library-dark.png">
    <img src="docs/screenshots/library.png" width="270" alt="The library, with typeset covers for articles and papers">
  </picture>
  &nbsp;
  <img src="docs/screenshots/triage.png" width="270" alt="Sorting unsorted items one at a time">
  &nbsp;
  <img src="docs/screenshots/collections.png" width="270" alt="Collections shown as stacks of covers">
</p>

## Why

The Kindle is a great place to read the things you save for later: blog posts,
arXiv papers, PDFs, whole web pages. The Kindle app is a poor place to keep
them in order. Collections are buried and slow to use, and everything you send
yourself shows up as the same grey "DOC" tile.

Shelfmark is the library manager I wanted and couldn't find. It doesn't open
books; you read on your Kindle and organise here.

## What you get

**A cover for everything.** Books show their real cover. Documents get a
typeset page that matches what they are: an article with its site name, a paper
with title, authors and an abstract, a PDF with a folded corner. You can also
rename an item or give it a cover from your photos.

**Collections that are quick to use.** Put an item in as many collections as
you like. File things from the long-press menu, select a handful and file them
together, or drag covers onto a collection in the iPad sidebar.

**An inbox for the unsorted.** Everything that is in no collection waits on the
Unsorted shelf. "Sort now" walks through it one item at a time: tap a
collection, move on.

**Clean up what you have read.** Delete documents you sent to your Kindle, one
at a time or many at once. Shelfmark never deletes books you bought.

**Kinds you define.** Book, article, paper and PDF come built in. Add your own,
such as newsletters or manuals, each with its own icon and cover style.

**Suggestions that stay on your device.** On an iPhone or iPad with Apple
Intelligence, Shelfmark suggests a collection for each unsorted item and labels
new items with the right kind. It uses Apple's on-device model, so your library
doesn't leave the device for this.

<p align="center">
  <img src="docs/screenshots/select.png" width="270" alt="Selecting several items to file or delete">
  &nbsp;
  <img src="docs/screenshots/detail.png" width="270" alt="An item with its collections">
</p>

### On iPad

A sidebar with your shelves, kinds and collections, and a wide grid of covers
beside it.

<p align="center">
  <img src="docs/screenshots/ipad.png" width="720" alt="Shelfmark on iPad with the sidebar open">
</p>

## Your Amazon account

Amazon offers no official way for other apps to read a Kindle library. So
Shelfmark does what you would do in a browser: you sign in on Amazon's own
page inside the app, and Shelfmark reads the same "Manage Your Content and
Devices" pages you could open yourself.

- Shelfmark never sees your password. You type it into Amazon's page.
- There is no Shelfmark server. Your library stays on your device.
- Reading your library changes nothing. Shelfmark sends collection changes to
  Amazon only after you turn on "Send changes to my Kindle" in Settings.
  Deleting a document always asks first, and you can't undo it.
- Amazon can change these pages at any time, and syncing may break until the
  app catches up. Shelfmark isn't affiliated with or endorsed by Amazon.

## Build it yourself

Shelfmark isn't on the App Store. If you have a Mac, you can build it and put
it on your own iPhone or iPad.

You need a Mac with Xcode 26 and a device on iOS or iPadOS 26. A free Apple
Account is enough; apps installed that way have to be reinstalled every seven
days, and a paid developer membership lifts that limit.

1. Clone the repository and open `Shelfmark.xcodeproj` in Xcode.
2. Select the Shelfmark target, open Signing & Capabilities, and choose your
   own team. Change the bundle identifier to something of your own, such as
   `com.yourname.shelfmark`.
3. Connect your device, pick it as the run destination, and press Run.

To look around without an Amazon account, run it in the Simulator and choose
"Try it with a sample library" on the first screen.

<details>
<summary>For developers</summary>

- Swift 6, SwiftUI and SwiftData. No third-party dependencies.
- The Amazon code lives in `Shelfmark/Amazon/AmazonAccount.swift`. I read the
  request names and shapes from the scripts Amazon's own page loads.
- On-device suggestions use Apple's Foundation Models framework
  (`Shelfmark/Intelligence/Classifier.swift`). Settings, Check suggestions
  measures how often they are right on your own library.
- Debug builds accept `-sampleLibrary` as a launch argument to load the sample
  library.
- `CI` builds the app for the Simulator on every push and pull request.
- `TestFlight` archives every push to `main` that touches the app and uploads
  it. It needs three repository secrets from an App Store Connect API key with
  the Admin role: `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8` (the contents
  of the `.p8` file). It also needs the team ID in
  `.github/ci/ExportOptions.plist` changed to yours.

</details>

## License

Shelfmark is open source under the [Apache License 2.0](LICENSE). You can use,
change and share it, as long as you keep the license and copyright notices.
