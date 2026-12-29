# Apps first — what andross is, and how we know it is done

> Written 2026-12-25, after a day of using andross for real: one messaging app,
> moved off a physical phone, receiving its messages on the Mac. This replaces
> the sentence at the top of `SPEC-phone-first-shell.md` ("andross is a phone,
> not an emulator frontend"). That spec moved the product from *emulator* to
> *phone*. This one moves it from *phone* to *apps*.

## The sentence

**andross puts the Android apps you can't avoid on your Mac, one copy per
profile. The Android phone behind them is plumbing.**

Nobody wants a phone on their Mac. They want the one app that has no desktop
version, they want its messages to reach them, and some want it twice, under two
logins. Running an `.apk` needs an Android system, so there is one. It should be
as present as the engine under a car's hood.

## The ruler

Hand andross to someone who has never seen it, on a Mac with nothing installed.

1. **To their app.** From first launch they reach their app, open and signed
   in, without typing a name for anything, without meeting a word from the
   banned list below, and without a dead end. Before the download starts they
   make two decisions: start, and agree to Google's terms.
2. **Messages find them.** With the window closed, a message to that app shows
   as a Mac notification within two seconds. Clicking it opens that app.
3. **A second copy.** The same app under a second profile takes a name and
   three clicks. Wherever the two copies appear (home, a notification) they
   cannot be mistaken for each other.
4. **Nothing is lost by accident.** No action destroys data without saying
   exactly what. Phones leave through the Trash. In folders andross shares
   with other Android tools, it removes only what it lists.
5. **Every number is measured.** A size or a time on screen comes from a
   measurement, not an estimate from memory.
6. **Nothing was taken away.** Several phones, window sizes, a separate
   phone window, installing an `.apk`: all still there, under Advanced, and
   none of it on the path above. One thing went, by decision and not by
   accident: making a phone on an Android without Google (finding 28).

A feature is done when the clause it serves passes on a phone created for the
test, and what could be checked by a machine is checked in CI.

## One name per thing

| the thing | its name | where it may appear | never |
|---|---|---|---|
| whose copy of an app this is | **profile** | everywhere | identity, sandbox, user, Owner |
| the running system | **Android** | everywhere | emulator, device, engine |
| one installed Android | **phone** | Advanced, and messages about a specific one | AVD, virtual device |
| an Android release | **Android 14** | Advanced | API level 34 |
| what installs Android | (unnamed; it just happens) | — | SDK, Homebrew, Java, JRE, sdkmanager, adb |

`Sources/AndrossUnitTests/Words.swift` holds the list. The tests read every
string in the app that is a sentence or sits on a line that puts text on
screen, and fail when one uses a banned word. Seven strings were excused while
andross had Homebrew and Java installed and had to name them; since it
installs Android by itself the list is empty.

## What the ruler found (2026-12-25)

Measured on the build at `184089c`. Screens photographed from a copy of the app
with no phones and no engine; sizes read from Google's package list.

| # | clause | found | state |
|---|---|---|---|
| 1 | to their app | First launch said "No apps yet. Drop an .apk file" to someone who has no phone; the way forward was two screens away. Home now says what andross is and has one button. | done |
| 2 | to their app | Creating asked for a name before it would start. The first one is named already. | done |
| 3 | to their app | Without Homebrew the only help was the text "see brew.sh", and "Create your first phone" still looked ready. andross now downloads Android itself: Google's package list says which three files, each is checked against the list's checksum, and the phone's settings are written directly. Nothing has to be on the Mac first. | done |
| 4 | to their app | Progress was a console: raw `sdkmanager` lines under a spinner, opening on yesterday's lines. Now a bar and one sentence ("Downloading Android: 839.5 MB of 1.99 GB"). The card's button now starts at once, asking for nothing but Google's terms, and a first phone ends started with the store open: 26 s from the press to the Play Store in front when Android was already on the Mac. What a name, another Android, a tablet or more storage need is behind "More Options…". The card states the download and the room in numbers ("Downloads 1.99 GB of Android from Google. Needs 14.68 GB free; this Mac has 22.07 GB."). A download that fails offers to try again, and terms agreed to once are not asked for twice. | done |
| 5 | to their app | Google's license terms were accepted on the person's behalf, by piping fifty `y`. Now asked before any download, and the dialog shows the terms themselves, as Google's list gives them for exactly what is about to be downloaded: the Android with Google Play comes under different terms from the rest, which a link to one web page did not show. | done |
| 6 | to their app | 24 strings shown to people used banned words (AVD, SDK, Homebrew, JRE, emulator, virtual device, purge). Reworded; the check that now guards them found the 24th. | done |
| 7 | messages | Works, measured: about 1 s, with the app not running and the phone 29 s after start. | done |
| 8 | messages | Quitting (⌘Q) turned Android off and notifications stopped, without a word. Opening andross did not turn Android on. After a restart of the Mac nothing started. Now opening andross starts Android (13 s from the open to Android up, with no press), unless something would have to be asked first; the first quit with Android on says what quitting does and offers to close the window instead; and Settings has "Open andross at login", off until asked for. Each has its switch. | done |
| 9 | messages | The batch after the Mac wakes, and a click on a notification opening the app, are built but have not been watched working. | unverified |
| 10 | a second copy | Possible, but found under Phones, and the copy was told apart by 9 pt text under its icon. Home now has a shelf per profile, with a + that offers what the other profiles have; Profiles has its own tile. | done |
| 11 | a second copy | Profiles showed Android's own word "Owner". The first is "Personal" until named, and any can be renamed. Android lets only a system app rename a profile, so the names live with andross. | done |
| 12 | nothing lost | "Delete all phones and their data" erased the whole of `~/.android` in place, adb keys included, and not through the Trash. Now it moves the phones to the Trash, names them first, and leaves the folder alone. | done |
| 13 | measured | "about 3 GB" was neither number. The download is 2.0 GB (1.55 system + 0.42 engine + 0.02 tools); unpacked it is 4.3 GB, and a phone starts at 1.4 GB. The app said "downloads about 2 GB, uses about 6 GB" and refused below 8 GB free. That was still wrong: see 19. | done |
| 14 | measured | The emulator can keep a copy of a phone's memory when it is ended, and start from it: 3 to 5 s where a fresh start takes 12 to 13, at 1.6 to 2.5 GB a phone. Three things seen on 2026-12-25 decide it. Started from a copy older than its storage, a phone is back at the moment the copy was made, and what was written since is gone for good. A copy made while Android shuts down is of a phone that is off, and a phone started from it never came up. And what Android had not yet written out when a copy was made is in the copy only. So a phone that shuts down properly (25) cannot keep one: andross makes none and starts fresh. One it finds, from an earlier andross or another tool, is started from once without making another, so that what was only in it reaches the storage, and removed once the phone is off, before anything can start from it again. Run: a file written and the plug pulled, read back whole after the one start from the copy (4 s) and again after the fresh start that followed (13 s), the copy gone in between. | done |
| 15 | nothing taken away | All there. The "Size" preset list and the phone's own window are legacy from the emulator-frontend days and now sit under the green light and Advanced. | done |
| 17 | messages | Which app is in front was read from the first focus line of `dumpsys window`. Once any app on the phone has stopped responding, that output opens with a copy of the screen as it was then, and andross read that moment for good: an app that would not open, or a screen that closed itself. Now only the phone's own screen is asked, as it is. | done |
| 18 | a second copy | A profile made from outside Android's own screens counts as not set up, so Android ignored the Home key in it, and it had a lock screen that came up at every switch in front of the app asked for. andross now marks its profiles set up and without a lock screen, as the first one is. | done |
| 19 | measured | A new phone refuses its first start unless the disk has 1.2 times what the phone may hold free: 12 GiB for the 10 it is given, though it then takes about 1.5. A Mac with 10 GB free passed the 8 GB check, downloaded 2 GB and got a phone that would not start. The check is now the unpacked download (2.2 times its size, measured) plus those 12 GiB, the create sheet says both numbers from Google's list ("Downloads 1.99 GB, needs 17.25 GB free to start" for the 10 GB every phone then got), and starting a phone for the first time is checked against the 12 GiB. Seen on the emulator itself: asked for 100 GB it said "need 122880.00 MB". How much a phone holds is now chosen when it is made: 8, 16 or 32 GB, 8 unless more is asked for, so a first phone needs about 15 GB free where it needed 17. It cannot be raised afterwards: a phone made with 6 still reported 5.8 G after its settings said 16. Run: with 20.08 GB free the 16 GB choice was refused with both numbers (it needs 20.62), and a phone made with 8 reported 7.7 G to Android. | done |
| 20 | to their app | A Mac with a phone but no Android (one made by another tool, or kept when Android was removed) had no way forward from home: both buttons said to create a phone. Starting such a phone now downloads the Android it names, with the same terms and progress. | done |
| 21 | nothing lost | Creating a phone wrote over one that was there if the name differed only in capitals, or was made while andross was open, or had its folder moved. Names are now checked against the disk, the way the disk compares them, and creating refuses a name that is taken. | done |
| 22 | nothing lost | "Remove Android" emptied the three folders wherever Android was, including the folder an earlier version shared with other Android tools. It now acts only on andross's own folder; elsewhere the choice is not offered and the screen says why. The uninstaller also says what could not be removed, where it said "complete" regardless. | done |
| 23 | to their app | An Android newer than the emulator on the Mac needs a newer emulator; Google's list says which. The list is now read for it and the emulator comes with the download. Bringing the emulator up to date when nothing requires it is not done. | done |
| 24 | to their app | A phone's name was fixed when it was made; the person who made andross could not find where to change theirs. The phones list has a pencil. It changes one line of the phone's settings and nothing else, and works while the phone is on. The dock's first tile is a phone again: it had become a screen with a play mark when the phones list left the dock. | done |
| 25 | nothing lost | Turning a phone off pulled its plug: the emulator was ended, not Android shut down. A file written a second before came back empty. A phone that kept no copy of its memory lost whatever its apps had not yet forced to disk, every time it was turned off or andross quit. Now Android is asked to shut down and given twenty seconds; only what is left after that is ended. 5 s where the plug took 3. The request has a limit of its own, since a wedged phone can leave it hanging. adb stops listing a phone before Android has finished writing, so off means the process is gone, not that adb is quiet; one stop waits for another, where a quit half a second after turning off used to end the phone mid-write (run: both off after 6 s, the file whole). While Android turns off nothing can be started, and the screen says so. | done |
| 26 | — | A second reviewer who had not seen the code read 9 to 12 of the changes above and reported twelve defects, three of them serious; 14 and 25 carry those. The rest: deleting a phone that was off turned off the one that was on (now only the phone being deleted is stopped); the explanation at the first quit would have held up the Mac shutting down (not shown for a quit the Mac asks for); a phone that cannot start raised an alert at every open (a start nobody pressed for fails into the log, and takes nobody away from the screen they are on); an .apk or a notification opened while Android was starting was dropped (it waits for the start); the first card kept the numbers of a choice that had not gone through; "Try Again" counted room a partial download already held and could show terms twice. | done |
| 27 | nothing left behind | An emulator that did not respond was asked once to end and then forgotten: turning off said "shut down", quitting went through, and the emulator stayed, holding its memory, with nothing left to turn it off. Now one that has not gone three seconds after being asked is ended outright. Run with the emulator frozen: gone 14 s after turning off, and the phone started again afterwards (12 s) with its files. | done |
| 28 | honest | "Open source — apps via Aurora Store" promised a store and gave none. The file was fetched from one fixed address on a host that no longer exists (no address for it at two public DNS servers, 2026-12-26; the project itself is alive and publishes elsewhere, under a different address for every version). The phone was made without it, a line in Activity said so, and the store button opened a file picker. What was fetched had never been checked against anything before being installed. Decided 2026-12-26: andross makes phones with Google Play and nothing else. The choice of kind is gone from the sheet, and with it the fetching, and the bare Android beside it. A phone on another kind that is already there still starts, and an .apk can still be handed to any phone. Whoever wants an Android without Google has the code. | done |
| 29 | — | Watched on 2026-12-26, neither seen before: "Restart the phone?" when moving a running phone to a window of its own and back (Cancel leaves it be; Restart is a proper shutdown, a file written just before read back whole after both); and a profile's name going with the profile when it is erased, the next profile made not wearing it. | done |
| 30 | nothing left behind | After andross quit, adb's helper went on running for good. Now andross starts it, notes which process that is, and stops that one at quit, once Android is off. It also knows as its own a helper running the adb it downloaded for itself, which nothing else runs. Left alone: any other helper, one another program is connected to, one with a device on its list, and any helper when a question about it gets no answer. A phone just turned off stays listed, as offline, for a moment after its process has gone, and is given up to 2 s to leave; for anything else listed there is no waiting. Run on 2026-12-26, with the adb another tool installed: gone after each of ten quits, two of them four seconds into a start; one started by hand before andross opened was still there afterwards, the same process, twice; with another adb command waiting on it, still there and that command still running, and gone after the next quit, when nobody was, twice. Not run: a phone on a cable, and the adb andross downloads for itself. | done |
| 31 | nothing left behind | Found while doing 30. adb commands started together with no helper each start one; all but the first abort, and macOS files a crash report. Five of six openings of andross without a helper filed one; three adb commands started together by hand filed one. With 30 that would have been every opening, so the helper is now started first and alone (0.06 s, three runs): more than a dozen openings since, no report. | done |
| 32 | — | The home screen had three columns over a dock of four. Tiles were the same 58 points in both but spaced differently, so no app sat above a dock tile. Both now take their measures from one place: the dock's four columns upright, and six in the wide window with the dock's four in the middle. Measured in photographs of the window at 2×: tiles begin at 80, 228, 376 and 524 in both rows, 116 wide; wide, apps at 252, 448, 644, 840, 1036 and 1232 over dock tiles at 448 to 1036. | done |
| 33 | — | What a Mac app has: Settings… in the app menu with ⌘,, and "click" where three sentences said "tap". Chosen from the menu while the phone's screen was shown and while the window was put away: the window came forward on Settings both times. The key itself was not pressed; the menu item was read to carry it. | done |
| 34 | nothing lost | Seen once on 2026-12-26: a quit that took 31 s where the others took 3 to 6, on a phone made about 80 s earlier. Probably not a slow shutdown at all: that copy of andross had had its settings cleared the same afternoon, so its first quit asked "Quitting turns Android off" and waited to be answered. The same thing was met again that evening, where the quit waited four minutes until it was answered and then took 5 s. Who answered the first one after half a minute was not established, which is why this stays open. | unverified |
| 35 | — | A third reviewer who had not seen the code read 30 to 33 twice. First reading, six defects, two of some weight: the helper was taken for andross's whenever none had been running as andross opened, whoever started it later; and quitting during a start could report that start as failed. Also: the notification feed went on asking after the phone through adb during a quit; a helper left by a crash was never recognised again; another program connected with no device of its own lost its helper; a phone on a cable cost every quit 2 s. Second reading, of the changes made for the first, five more: a time limit added to asking adb what is on made "no answer" read as "nothing is on", which could have had a running phone moved to the Trash (taken out again; a helper that has stopped answering can still hold up a quit, as before); a helper started by an ordinary adb command during a first download went unnoted; a question to the system that got no answer read as "nobody"; the note of the process was written in the Mac's time zone and language of the moment; the feed could come back during the same quit. All changed, and what could be run was (30). Third reading, one: an adb command andross was still repeating for a phone now off could start a new helper just after the old one was stopped; once andross is on its way out its adb commands no longer run. | done |
| 36 | — | Settings looked like neither an iPhone's nor a Mac's: tick boxes with the name to their right, on cards with a drawn edge. Inside the phone the model is an iPhone: rows grouped on flat panels, a small heading above, a note below, the name on the left and a switch on the right. Tick boxes stay in one place, the choices of what to uninstall, where nothing happens until a button is pressed and a switch would say "now". Phones and Profiles sit on the same panels. Pages scroll without a bar, which had pushed a long page off centre; the activity log keeps its own, the only sign there that there is more to read. A switch whose change is refused (the phone would have to restart, and the answer is Cancel) is drawn again where the setting is. Photographed top to bottom at phone size. Run by clicking the switches inside the app: one stored its change and changed back; one refused by Cancel in the restart question read "on" before and after. The other refusal, during a start, runs the same line and was not run. | done |
| 37 | nothing lost | An app could not be removed from andross at all, and nothing answered a right click. An app on home now has a menu: Open, and Remove…, which needs Android on. Removing is asked for twice and said exactly: the app, its login and everything it keeps on this phone, that a copy in another profile stays, and that it cannot be undone; Cancel is the first button. When Android does not confirm a removal, an alert says so and points at home for what is still there, since no answer is not "still there"; home is read again behind it. Not during a quit. Run on a phone made for the test, the words of each alert read back: Cancel left the app; Remove took it from that profile; with the app in two profiles, removing the second profile's copy left the first's, and the alert named both; a removal Android answered no to was said. A stopped profile's copy was removed by asking Android directly, not through andross. Not run: an app installed from the store, with data of its own. | done |
| 38 | — | More of what a Mac app does. Esc leaves a page, as it leaves a sheet; while a name is being typed or edited on the page it drops that name, and the next one leaves; a key held down counts once. One handler decides, whichever field the cursor is in or none: tied to the field, Esc did nothing unless the cursor was in it. In the sheet that makes a phone, Return is Create and Esc is Cancel. The window lights are grey while andross is not the app in use, in colour with the pointer over them, and show what each does only then (after switching to another app with the pointer resting on them, grey until it moves off and back); red and yellow are the system's, green stays andross's. The View menu has the four window sizes, where it had a sidebar command with nothing to toggle; Help opens the project's page, where it answered that there was no help. ⌘M minimizes: the system's item asked a yellow button this window does not have, and did nothing. The window changing shape is not animated for somebody who has asked for less motion. How it was run matters here. The first run handed Esc to the window's key-equivalent step directly, which proved only that the button answers. The later ones gave key-downs to the app where pressed keys enter it: Esc from Settings and from Profiles went home; a name typed into "Add a profile" and Return added the profile; ⌘, opened Settings; ⌘M minimized; ⌘W, which already went the red light's way, left the phone's screen and the screen was back when the window was. Esc with a phone's name open dropped the edit and stayed, with the cursor in the field or not, and the next one went home; after leaving for Settings with a name open, Esc there went home; Esc with a name half typed under "Add a profile" emptied the field and stayed, and the next one went home. Some of these were run with the screen locked and the app not in front, where the keys arrived all the same. Not run: any key pressed by hand, the menu items chosen by hand, less motion switched on, a name typed through an input method (whether Esc or Return meant for the input method is taken by the page first is not known). | done |
| 39 | nothing lost | After the window was closed and brought back, nothing typed arrived: not a profile's name, not a phone's, not Esc. Reported by hand on 2026-12-28, and then measured. The code had said a borderless window never becomes key, which was wrong in a way that hid this: AppKit answers that the window cannot become key, makes it key all the same when the app first comes forward, and refuses when the window is hidden and shown again. From then on a click still put the cursor in a field, and the letters went nowhere. The window now answers that it can become key (KeyWindow.swift: the answer is changed on SwiftUI's window class, for this one window, since that class cannot be subclassed from here). Run both ways on one test build, which could leave the call to KeyWindow out: the app in front, the window hidden and shown again, a click and two letters handed to the app where real ones enter it. Without the change the window was not key and the field kept its text; with it the window was key and the two letters were in the field, Esc dropped the edit, the next went home, and ⌘, then Esc went to Settings and back. Not run: any key pressed by hand on the changed build; Return after reopening; a click on a window light or a dock tile as the first click after another app; the popovers and the sheet; any macOS before 27. | done |
| 40 | nothing lost | Two profiles can be given the same name: "Add a profile" took a name twice and made two. The alerts that name a profile then cannot tell them apart. | open |
| 41 | — | Typing at the phone with the Mac's own input method. Keys go to the phone before any input method has composed them, so pinyin, zhuyin and kana never engaged, and Chinese went in by pasting it from elsewhere. Now, when the Mac's input source is one that composes, the first key that starts text dims the phone and opens a Mac text field at its foot (how it looks is finding 44). The input method composes in it; Shift-Return breaks the line; Return puts the whole text on the phone and closes the field; Esc closes it and drops the text. With the window hidden or minimised, or the stream stopped, the field closes and keeps its text for the next opening, less whatever was still being composed. Leaving on purpose drops it, since nothing knows which place on the phone it was written for: the island's Back (which then goes no further), Home and Recents, Exit Screen, opening an app from home. "Composes" is two of the system's own marks together: the source is not a keyboard layout, and it cannot type ASCII. On the Mac this was built on that is false for ABC and true for Pinyin and for Japanese. Either mark alone is wrong (Russian, Greek and Thai layouts cannot type ASCII; the Japanese method's Roman mode is not a layout). Not covered: a method that composes and can type ASCII, as Vietnamese Telex does; its keys go to the phone as before. With a source that does not compose every key goes straight to the phone as before, and so do space, Return, Delete, the arrows and Esc while the field is closed. It reaches the first profile and one that runs alongside it, and not one that takes turns (finding 42). This is not what an input method inside Android would give: the text is not in the app's own field until Return, and unless it is one line of plain ASCII of 300 bytes or less it arrives over Android's clipboard, which it replaces. Run on a test phone (Android 14), with keys made inside the process from system-style events (those made with `NSEvent.keyEvent` are not composed at all). Pinyin: n, i composing as "ni", space giving 你; Delete and Esc editing the composition; Shift-Return; Return, after which the phone's field held the text (a one-line field took the line break as a space); several keys posted at once, none lost. Japanese: n, i giving に, Return taking it, Return sending it. ABC: letters reaching the phone's field, the Mac field staying closed. Found by hand first, then measured: the key that opened the field was lost. The input context has to be activated by hand before that key is handed over: with the line the letter is composed, without it the field opens empty. Found by review, then measured by logging what is sent to the phone: Return or Esc held a moment too long went on, after closing the field, as Enter or Back on the phone. The repeats of the key that closed the field now go nowhere (text sent once and no key after it; a fresh Return is Enter again; the same for Esc and Back). Found by the second review and run: a key held inside the field counts once (Esc held on a composition drops the composition and leaves the text; Return held on one takes it and does not send). Also run: undo after a send does not bring the sent text back; a composition left in the middle of a text goes and the text around it stays; the text is there again after leaving the page and returning, and what was being composed is not; Tab stays in the field. Two things that read right and drew nothing: colours set on these views' layers (under the SwiftUI host they are drawn into a layer further up; they are drawn now), and a material behind white text (pale grey over a white page; a dark colour of its own now). On the phone, after a Return that goes over the clipboard, Android says "… pasted from your clipboard": 5 times of 5 with the phone's setting as it ships, 0 of 2 with `clipboard_show_access_notifications` at 0. andross left that setting alone then; finding 43 changes that. A clipboard preview also came up at the lower left once in seven; what brings it was not found. Changed on the way in how any text is sent, ⌘V included: plain text past 300 bytes was cut short without a word, and a line break went as the Enter key, which in a chat sends the message halfway; both go over the clipboard now, ⌘V leaves out the breaks a copy ends in, and text past scrcpy's own clipboard limit (256 KiB) is cut there. Those are checked as bytes by the unit tests and no further. Not run: keys pressed by hand on the final build; zhuyin; a chat app; a field that refuses a paste; ⌘V of anything, on a phone; where the candidate window sits; Option-Return; Control-Return (on this macOS it seemed to open a menu instead: keys stopped arriving until the app was brought forward again); ⌘W or ⌘M with the field open; the stream stopping with the field open; the island's buttons with the field open; the keyboard taken from the open field and given back; a layout that cannot type ASCII; a very long text. | done |
| 42 | nothing lost | Text that goes over the clipboard does not arrive in a profile that takes turns with the others. Measured on a test phone with a second full Android user in front: plain letters typed from the Mac landed in its field, Chinese sent from the Mac's text field did not, and a paste key pressed afterwards in the first profile produced it there. The streaming server fills the first profile's clipboard whichever profile is in front. A profile that runs alongside the first (the work kind, which is what andross makes first) is not affected: in a field of an app in such a profile both the letters and the Chinese arrived. This is as old as ⌘V for Chinese; finding 41 makes it matter, since it is how composed text travels. | not to be fixed: profiles that take turns are to go (see "Decided", 2026-12-29); stands until they do |
| 43 | — | Android's line "… pasted from your clipboard" came up for every message typed in the Mac's text field (finding 41). andross now turns off Android's own switch for it ("Show clipboard access", under Privacy; `clipboard_show_access_notifications`). Kept as narrow as it would go, after review: for the first profile only, and only when andross is about to use the phone's clipboard itself, which is when the text field opens or when a ⌘V carries more than keys can type; once for each showing of the screen. Somebody who types plain letters keeps Android's setting as it was. A profile that runs alongside the first follows the first one's setting and not its own (measured: first at 0, its own unset, no line; first at 1, the line; both at 0, no line), so it needs none. One that takes turns is left alone: the text does not reach it (finding 42), and turning its notice off would cost it the warning for nothing. The cost, in full: Android is also silent about clipboard reads andross has no part in; the setting stays off after andross has quit or been removed; turned on again by hand in Android, it is off again the next time the screen is shown and andross uses the clipboard (not before: once for each showing). The README says so; nothing in the app does. The call does not hold up the text, so the first ⌘V of Chinese in a showing may still show the line. A refusal is logged and tried again the next time. Run on a test phone (Android 14), with the setting unset in the first profile and in one that takes turns: after the screen was shown and plain letters typed, still unset; after the text field opened, 0 in the first and still unset in the other; a message then sent over the clipboard arrived with no line on the phone. Not run: ⌘V of Chinese; a phone that refuses the setting; the setting turned on again by hand in between. | done |
| 44 | — | How the text field of finding 41 looks, and what a click does. It was a low bar at the foot of the screen with an arrow button and a line of words under it. Now it is a panel over the part of the screen Android's keyboard takes (36% of the height, and never under 168 points, which is two whole lines in the field when the phone lies on its side, by the sum and not by a photograph; the keyboard measured 835 of 2400 pixels), the field filling it, and under the field two buttons of the same width that name their keys: Cancel with the Esc mark, Send with the Return mark. The words are gone. A click on the dimmed phone is Cancel and goes no further; a click on the panel beside the field and the buttons changes nothing. Run on the test phone, logging what is sent: click between field and buttons, field still open, nothing sent; click on the dimmed phone, field closed, text dropped, nothing sent (the same click with the field closed sent a touch, so the log would have shown one); Cancel, closed and nothing sent; Send, text sent once; Send with letters still being composed, the letters sent as they stood. Found by review and then run: the second click of a double click, on Send or on the dimmed phone, found the phone under it once the first had closed the field, and down there is Android's keyboard with its own Enter; the clicks of the run that closed the field now go nowhere (double click on Send: the text sent once and no touch; on the dimmed phone: nothing sent; a fresh single click after it is a touch again). That was read in the code and not seen to go wrong first. A drag on the dimmed phone is not a click and leaves the field and its text (run), also one that ends where it began (second review); nor is the second click of a double click a cancel, since coming back from another app the first only brings andross forward (second review; the click was run as one counted the second of two, not as a return from another app). Left as it is: a double click on the island's Back with the field open closes the field and then sends Back, which two clicks on Back may well mean. ⌘-drag there moves the window (not run). The click that comes back from another app only brings andross forward (not run). A press on Send let go after Esc sends nothing and leaves the button as it was (run). Three things about the edge, each read off the pixels of a photograph. The panel, at 97% in the build that was photographed (96 in the bar before it), came out at about 80, with the keyboard showing through; it is opaque now. The screen's hairline ran over the panel, bright against the dark; the panel is above it now. And in the round corners a brighter line stayed: the panel and the phone's picture were each cut to the same shape, their soft edges fell on the same pixels, and the keyboard showed between them. The panel is cut half a point wider than the screen (cut first, then widened: widened first, the cut stays at the screen's size with a rounder corner, and the line got brighter). After that the pixels through the corner go from the panel's grey to the frame's black with nothing lighter between. Then, seen by its owner: the field sat 16 points in from the sides and 14 from the top under a corner of another radius, so the top looked thinner than the sides. A first answer gave each shape its own corners (a large one next to the screen's corner, small ones next to a neighbour); its owner's answer to that was that Apple's buttons are capsules now. So: everything in the panel is 20 in from every edge; the two buttons are capsules; and 20 is what makes a capsule's end turn about the centre of the screen's corner, since its radius is the corner's (45) less the space, 25, and its height twice that, 50. The field has the same 25 at all four corners. The panel's upper corners are the screen's own; its lower ones are the screen's by being cut to it. All of it is drawn with the curve the screen is cut with and not a plain arc (third review: the same radius is not the same curve). Read off the photograph: 20 from the left edge to the field, 20 from the panel's top to the field, 20.5 from the buttons to the foot. A click beside the round upper corners is on the phone, and so a Cancel (not run). A button is clicked on its shape and not on the rectangle round it (fourth review, then run: in the corners of each button's rectangle, outside the round end, nothing happened; on the round end, on the middle line, Cancel cancelled and Send sent once). The clicks were run again on this build with the same results; a drag out and back to where it began left the field and its text, and so did a click counted as the second of two. Not run: a click by hand; the buttons with VoiceOver; a window too short for the least height; a phone whose keyboard is taller than the panel. | done |
| 45 | — | The dock on the home screen had 20 points round its tiles at the sides and 12 above and below, and looked pinched. It is 16 on all four sides now, which is the space between two tiles, and the dock's corner (30) is a tile's corner (14) plus that, so the two turn about one centre. One measure in `HomeGrid` beside the tile's, so the next change moves both. Read off a photograph of the home screen: 16 from the dock's left edge to the first tile, 16 from its top. With the names showing (pointer over the dock) the letters end about 18 above the dock's foot. Not looked at: the dock without the names; the wide window, where the tiles are 40 apart and the inset is still 16. The dock's distance from the window's edge was 24 at the sides and 20 below; it is 24 below as well now (read off the photograph: 24 and 24), which with the dock's corner of 30 comes within a point of the window's own, 55. | done |
| 46 | — | macOS asked, at each new build's first start, whether "andross" may "access files on a removable volume". Who asks for it was read from the system's log (subsystem `com.apple.TCC`, service `kTCCServiceSystemPolicyRemovableVolumes`): the process touching the volume is adb, the helper andross starts as it opens, and andross is named because it started it; four starts of andross in two days, four entries, each in the second the helper started. Not andross's own code, and not `lsof`, which was the first guess. The Mac it was seen on has one removable volume, a card in a USB card reader. What in adb does it was then tried with a helper started alone, on a port of its own, from a small app of its own: the entry at 3 starts of 3 as adb ships (37.0.3), at 2 of 2 with `ADB_LIBUSB=0`, at none of 4 with `ADB_USB=0`; two more starts are not counted, made while the first question was still on screen unanswered, when nothing is logged. So it is the helper's look over the USB devices for phones, and andross, which uses no phone on USB, now sets `ADB_USB=0` for everything it starts. The cost: a helper andross started does not list a phone on USB. The way round (README) is to quit andross, run `adb kill-server` (a helper can outlive andross: one that something else was using, or one andross did not note as its own), start a helper of one's own with any adb command, and open andross, which uses the one it finds; stopping the helper with andross open does not do it, since andross runs adb every few seconds and starts its own again (review, by reading; not run). A helper that is already running when andross opens is left as it is, an earlier andross's too, and goes on looking at USB until it ends. Checked by the unit tests, which first take the variable out of their own environment: a program started through Shell is told so; the process's own environment says so; a program started with no environment of its own, as the notification feed and scrcpy's server are, inherits it; and what Foundation hands back as the environment, which is what the emulator is given a copy of, has it. Seen to fail: with both places that set it taken out, the first two failed (the third was added after); with only the process-wide one taken out, the second and third failed and the first passed, as it should. Then run, with the change installed: andross opened by its owner with no helper running beforehand; the helper it started had `ADB_USB=0` in its own environment (read from the process), and the log held no entry for removable volumes in the half hour round it, where each of the four starts before had one in the second the helper started; other services were being logged in the same minutes. Once, on one Mac. Not solved here: why the question came back at every build, which is that a build signed with no identity is a new app to macOS each time (the log's words: "Failed to match existing code requirement"); the same holds for every other permission. | done |
| 16 | — | Every start forced the phone's DNS to 8.8.8.8, whatever network the Mac was on. It dated from the first commit with no reason given; it is a common cure for an Android that cannot resolve names. It also kept a phone from resolving what only the Mac's own network resolves. Watched on 2026-12-25 and again on 2026-12-26, on one Mac whose resolver is a private one: without the setting names resolved 4 s and 2 s after Android was up (with it, 2 s), and the Play Store opened. (A first look said they did not: it asked before the network was up, in both cases.) Removed, as a change of its own. Not watched: another network, a Mac behind a proxy or a captive portal. | done |

## What each piece must do to be done

**Home.** Shows apps, grouped under the profile that owns them. With one
profile there is no heading. A heading has a + that offers the apps another
profile already has. Opening an app in a profile that isn't in front brings
that profile forward first (measured at five to nine seconds, and more the
first time a profile is ever opened); nobody "switches". Three states exist besides
apps: *no Android yet* (one card: what andross is, one button), *Android but no
apps* (one card: open the store), *starting* (the mark rising). Done when the
ruler's clauses 1 and 3 pass and a 40-character app name, a 30-character
profile name, 30 apps and 0 apps all lay out without clipping or overlap.

**Profiles** (dock). Lists profiles with their own names, renames them, adds
one, erases one. Erasing says how many apps and whose logins go with it.
Android runs one extra profile beside the first; a third is a separate one that
andross brings forward when its app is opened. That limit is explained once,
when the first such profile is added; after that the page only marks such a
profile "takes turns". Android holds four profiles on these phones, and says
so when a fifth is asked for.

**Getting Android.** One button. Terms shown, agreed by the person. No name
asked. One line of progress in words, a percentage when there is one, details
on request. Ends with the store open. A failure says what failed and offers to
try again. No Homebrew, no Java: andross downloads Google's three packages
itself, checks them against Google's checksums, and writes the phone's
configuration directly. A Mac that already has the Homebrew engine keeps using
it.

**Staying reachable.** Opening andross starts Android. Closing the window
leaves it on. Quitting says once that notifications stop. "Open at login" is one
switch, off until asked for.

**Advanced** (in Settings). Phones (add, start, shut down, delete to the
Trash), Android versions, window options, activity, uninstall. Uninstalling
removes only what andross put there, and phones go to the Trash.

## Order of work

1. Truth and safety: findings 5, 6, 12, 13 and the vocabulary check in CI. Done 2026-12-25.
2. Home by profile, the Profiles page, phones into Advanced: 1, 2, 10, 11.
   Done 2026-12-25. Photographed on a phone made for the test with three
   profiles, a 30-character name, a CJK name, 31 apps and an empty profile.
   Not looked at: a 40-character app name. Opening an app in each kind of
   profile and leaving it again was run in every direction.
3. Android without Homebrew or Java: 3, 5, and the progress half of 4. Done
   2026-12-25. Run on a copy that keeps Android in a folder of its own, with
   a space in its path: from "Agree and Download" to a phone took 2 minutes
   (1.99 GB), and that phone started in 35 s with the Play Store and its
   navigation bar. A download stopped at 405 MB carried on from there and
   still matched Google's checksum; a wrong file of the right size was refused
   and removed, and the next try fetched it afresh. Uninstalling took the
   phone to the Trash and the Android folder away, and left other phones and
   the keys alone. A phone made this way also started from the place Homebrew
   used. Started side by side, a phone made by Google's tool (141 lines of
   settings) and one made by andross (19) had the same hardware once six
   lines were added; without one of them Android hides its navigation bar.
   A reviewer who had not seen the code then reported eleven defects; 19 to
   23 are the ones that mattered, and the run was repeated after them (128 s
   to a phone, 32 s to start it, a phone missing part of its Android fetched
   it on being started, and the app kept working while the terms were open).
   On 2026-12-26, each from a choice in the sheet to a phone that was on:
   Android 15 (170 s to the Play Store), Android 13 (171 s), and Android 14
   without Google (55 s to a phone, 16 s to start it; see 28 for its
   store). Not run: a disk that is short of room for a download (short for
   a first start was run, see 19), a network that drops by itself (the stop
   was made by ending andross), a name that clashes, an emulator too old
   for its Android. Not handled: two copies of andross downloading at once.
4. One step from the card to the store, with progress in words: 4. Done.
   Run: the press with Android on the Mac (above); with Google's list made
   unreachable, the refusal, "Try Again" once the list was back, and the
   terms after it, declined, leaving nothing behind. On 2026-12-26 the press with no
   Android on the Mac, in one go: terms agreed at 5 s, the Play Store in
   front at 205 s. Not run: a download that fails halfway and is tried
   again from the dialog.
5. Staying reachable: 8, 9, 14, 16. Done but for 9.
   Run, in a copy limited to one test phone: Android up 13 s after opening
   with nothing pressed, and not started with the switch off; a file written
   just before turning off, and one just before quitting, read back whole
   after the next start; a planted leftover copy of memory gone at the next
   start; the first quit answered "Close Window" (window away, Android on),
   the second quit done in 5 s with nothing left running; the login switch
   on and off, as macOS reported it. After the second review (26): turning
   off and quitting half a second later; a start asked for while turning
   off; a phone with a copy of its memory left by a session ended the old
   way. On 2026-12-26: a phone powered off from inside Android and
   andross quit a second later (both gone after 5 s, the file written just
   before read back whole; adb still listed the phone at that second, so
   the stretch where it no longer does was not the one met); an .apk handed
   in while Android was starting, installed once it was up; with two
   phones, the one that was off deleted while the other stayed on; a frozen
   emulator (27). Not run: a login (the switch was set and cleared, nobody
   logged out), a quit asked for by the Mac shutting down, two phones on at
   once.

## Decided: a phone has two profiles, and andross makes no third (2026-12-29)

Decided by andross's owner; not built yet. Until it is, the code and the
Profiles paragraph above still describe a third profile that takes turns.

**The line.** The Mac's side is andross's: the window, the keyboard and the
Mac's input methods, the clipboard, notifications, turning Android on and off,
getting it. Inside Android, andross does only what is done once and is then
over: making the one profile that runs beside the first, turning a setting
off. It does not do what means following Android's state from then on.

**What falls outside it.** A profile that takes turns. andross has to know at
every moment which profile is in front, and what goes wrong there is
andross's to answer for: finding 18 (a lock screen at every switch, in front
of the app asked for) and finding 42. Finding 40 is not of this kind and
stays open.

**What andross will be.** The first profile and one beside it: two copies of
an app, each with its own login, both running. It makes no third, and says so
where one would be asked for. Whoever needs more makes another phone.

**What goes when it is built.** Bringing a profile forward and everything that
waits on it, the "takes turns" mark and the explanation shown before the first
such profile, the limit of four. Finding 42 goes with it and is not to be
fixed: the fix would be a program of andross's own inside Android, setting the
clipboard for whoever is in front through a part of Android that is not
published, to be kept working across Android's versions.

**What was counted.** andross is about 10,300 lines. Of about 21 kinds of
command it gives Android, 7 are about profiles (make, start, bring forward,
remove, how many, who is in front, give an app to one). Counted by searching
the source for the commands' names, so roughly. How many lines go was not
counted.

**To settle when it is built.**
- A phone that already has a profile that takes turns: it holds somebody's
  logins. It is not to be removed or hidden without its owner asking; what
  andross shows for it has to be decided and tried.
- Whether Android's own screen for adding a user is there on Google's image
  was not looked at. If it is, a third profile made there is Android's, and
  andross has to do something sensible when it meets one.
- The README's line on profiles and "Where the limit is" below change with
  the code, not before.

**Considered and not chosen.** Less: andross as a window only, with Android's
own home screen. Smaller still, but apps would no longer come first and two
copies of an app would be the person's to arrange. An app that clones other
apps inside Android was looked at as a way to hand profiles back: the ones
phone makers ship are not in Google's image, the ones from the store run the
app inside themselves and see all of it, and the open ones use the same work
profile andross already makes with one command.

## Where the limit is

- An `.apk` cannot run without an Android system. andross hides it; it cannot
  remove it. It costs 4.3 GB of disk once, about 1.4 GB per phone, and 2 GB of
  memory while on.
- Android allows one profile beside the first. More need a switch (hidden
  behind opening the app) or another phone. The switch is to go: see "Decided"
  above. Profiles separate logins and data;
  they share one network address.
- Screens an app marks as secure arrive black in the stream. The engine's own
  screenshot sees them; using it as a fallback is not built.
- Google's system image is Google's to distribute. andross downloads it from
  Google on the person's Mac, after they agree to Google's terms, and never
  ships it.
