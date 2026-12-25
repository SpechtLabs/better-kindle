# Shelfmark

An iPhone and iPad app for organising a Kindle library: books, and the
articles, papers and PDFs sent to the Kindle. It manages the library; it does
not open books for reading.

## What it does

- Shows every item with a cover. Books use Amazon's cover image. Documents,
  which the Kindle app shows as a blank "DOC" tile, get a typeset page in the
  style of their kind (article, paper or PDF). The body text on those pages is
  placeholder lines, not the document's real text.
- Collections, with an item allowed in several. File items from the long-press
  menu, by selecting many at once, by dragging covers onto the iPad sidebar,
  or one at a time with "Sort now".
- An Unsorted shelf holding everything that is in no collection.
- Rename an item, change its kind, or give it a cover from Photos. These
  changes stay in the app.

## How it talks to Amazon

Amazon has no public API for a Kindle library. The app signs in through
Amazon's own page in a web view and asks the "Manage Your Content and Devices"
backend for the list of books and personal documents
(`Shelfmark/Amazon/AmazonAccount.swift`). These endpoints are undocumented and
can change.

Collections sync both ways. Collections and their contents are read from the
Kindle account on every sync. Changes made in the app (create, rename, delete,
add and remove items) are sent to Amazon only when "Send changes to my Kindle"
is on in Settings; it is off by default. The request names and shapes were read
from the scripts Amazon's own page loads.

## Build

Open `Shelfmark.xcodeproj` in Xcode 26 and run. It needs iOS 26.

To start with a made-up library, pass `-sampleLibrary` as a launch argument
(debug builds), or choose "Try it with a sample library" on first launch.

## Sorting help from Apple Intelligence

On devices with Apple Intelligence, Shelfmark uses Apple's on-device model
(the Foundation Models framework) for two things. Nothing leaves the device.

- **Collection suggestions.** In the sorter, each unsorted item gets a
  suggested collection, judged from what your collections already hold.
- **Kinds.** New items are labelled as a book, article, paper or PDF, or as
  one of the kinds you define under Settings, Kinds. A kind you pick by hand
  is never replaced.

Settings, Check suggestions measures how often the suggestions are right on
your own library. Without Apple Intelligence there are no suggestions, and
documents are labelled by simple rules on their titles.

## Builds

- `CI` builds the app for the simulator on every push and pull request.
- `TestFlight` archives every push to `main` that touches the app and uploads
  it to TestFlight. It needs three repository secrets from an App Store
  Connect API key with the Admin role: `ASC_KEY_ID`, `ASC_ISSUER_ID` and
  `ASC_KEY_P8` (the contents of the `.p8` file).
