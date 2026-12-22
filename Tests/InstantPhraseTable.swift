import Foundation

// What people say, and what the instant commands make of it: checked by `runInstantTests` in InstantTests.swift on the
// made-up Mac of `InstantTestMac`, where it is Monday, December 21, 2026, 4:32 PM in Toronto. Left of the arrow what a
// phrase comes to, as `InstantTestMac.brief` says it; answers are there in full.

enum InstantPhraseTable {
    /// Understood in English, or the same in both languages.
    static let english = #"""
    open Safari <- open Safari | Open Safari. | can you please open Safari for me? | bring Safari to the front
    open Safari <- can we open Safari | jump to Safari | open Safari thanks | open Safari, Wingsuit | hey, open Safari
    open Safari <- OPEN SAFARI | open safari!!! | open   safari
    open Safari + sound to 30 <- Hey Wingsuit, open Safari and set the volume to 30 | Open Safari. Set the volume to 30.
    open Spotify + sound to 30 <- open Spotify and set the volume to 30
    open Notes + open Safari <- open Notes and Safari
    open Notes + open Safari + open Mail <- open Notes, Safari and Mail
    sound up <- volume up | louder | turn my volume up please | make it louder | crank it up | increase the volume | turn it up
    sound up <- bump the volume up | wingsuit volume up | turn the volume back up
    sound up bit <- turn it up a bit | turn the volume up a little bit more | a bit louder | a little louder please
    sound up bit <- a little bit louder
    sound down lot <- turn the volume down a lot | way quieter
    sound to 50 <- set the volume to fifty percent | half volume | volume 50 %
    sound to 30 <- volume 30%
    sound to 100 <- volume to max | max volume | full volume | turn the volume all the way up | set volume to max
    sound to 100 <- volume max please
    sound mute <- mute | turn the sound off | sound off | turn off the sound | silence | Wingsuit, mute | volume mute
    sound mute <- sound mute | mute the sound | turn the volume off
    sound unmute <- unmute | turn the sound back on | sound on | turn on the sound | unmute the mac
    media next <- next song | skip this song | next track please | skip to the next song | go to the next song | next track
    media next <- skip the song | skip to the next track | play the next song | change the song
    media pause <- pause the music | stop the music | stop playing | hit pause | pause | pause it | pause this | pause the video
    media pause <- pause the podcast | stop the song
    media play <- play | resume | play some music | unpause | play the music | start the music | continue the music | hit play
    media play <- play music | Press play | play the song
    media playVideo <- play the video | resume the video | unpause the podcast | continue the movie
    brightness up <- brighter | make the screen brighter | turn up the brightness | increase brightness
    brightness down <- turn the brightness down | the screen is too bright | dim the screen | dimmer | darker
    brightness down <- make the screen darker | lower the brightness
    brightness to 80 <- set brightness to 80
    dark mode on <- dark mode | turn on dark mode | switch to dark mode please | put my mac in dark mode | turn dark mode on
    dark mode on <- enable dark mode | change to dark mode | go dark mode | dark mode please
    dark mode off <- turn off dark mode | switch to light mode | turn dark mode off | disable dark mode | light mode
    dark mode off <- turn on light mode
    display lock <- lock the screen | lock my mac | lock my computer | lock screen
    display off <- turn off the display | turn my screen off | put the display to sleep | screen off | turn off the monitor
    display screenSaver <- start the screen saver | start screensaver | screen saver
    window minimize <- minimize | minimize this window | minimize it | minimise this | minimise
    window close <- close this window | close the window | close the front window
    page newTab <- new tab | open a new tab | create a new tab | open another tab | open a tab
    page reopenTab <- reopen the closed tab | reopen the last tab | reopen the tab I just closed | bring back the closed tab
    page reopenTab <- undo close tab
    page nextTab <- next tab | switch tabs | go to the next tab
    page tab 3 <- go to tab 3 | tab 3 | open tab 3
    page tab 2 <- go to the second tab | switch to tab 2 | open the second tab
    window full screen on <- full screen | make this window full screen | go full screen | fullscreen | make it full screen
    window full screen off <- exit full screen | leave full screen | turn off full screen | get out of full screen
    window leftHalf <- move this window to the left half | left half | snap the window to the left | move this to the left half
    window maximized <- maximize the window | make the window fill the screen | maximise | fill the screen
    window centered <- center this window | center it
    window nextDisplay <- move the window to the next display | move window to my other monitor
    window nextDisplay <- move this window to the other screen
    page zoom in <- zoom in | make the text bigger | make the page bigger
    page refresh <- refresh the page | reload | reload this page | refresh | refresh this
    page back <- go back | back | go back a page | previous page
    page scroll down <- scroll down | scroll | scroll down more | keep scrolling
    page scroll down bit <- scroll down a bit
    page pageDown <- page down | page down please
    page top <- scroll to the top | jump to the top | go to the top | go to the top of the page | scroll to the top of the page
    page top <- back to the top
    page bottom <- go to the bottom of the page | scroll to the bottom | scroll all the way down
    page copy <- copy | copy that | copy the selected text | copy it
    page paste <- paste | paste here | paste that
    page selectAll <- select all | select everything | select all of it
    page undo <- undo | undo that | undo it | undo the last change
    page redo <- redo | redo that
    page save <- save | save the document | save it | save this
    page print <- print | print this page | print it
    system missionControl <- mission control | show all my windows | show all windows | show me all my windows
    system missionControl <- open Mission Control
    system showDesktop <- show the desktop | show me the desktop | show my desktop | hide all windows
    system apps <- launchpad | show all apps | open Launchpad | show me all my apps
    system spotlight <- open spotlight | spotlight
    system emoji <- open the emoji picker | show me the emoji picker | open emoji | emoji
    system screenshot <- take a screenshot | screenshot | take a screenshot please | take a screenshot of my screen
    system screenshot <- take a full screenshot | grab a screenshot | screen capture
    system screenshotArea <- take a screenshot of an area | screenshot an area | take a screenshot of part of the screen
    system screenshotArea <- capture an area
    system screenshotPanel <- record my screen | start a screen recording | screen recording | open the screenshot tool
    system screenshotPanel <- start recording my screen
    settings Wi-Fi <- open Wi-Fi settings | wifi settings | open Wi-Fi
    settings Sound <- open the sound settings | open System Settings to Sound
    settings Bluetooth <- go to bluetooth settings | open bluetooth
    folder downloads <- open downloads | open my Downloads folder | show my downloads | open the downloads folder in Finder
    folder trash <- open the trash | open the bin
    folder documents <- open documents | open my documents
    folder iCloudDrive <- open iCloud Drive
    go to example.com <- go to example.com
    go to github.com/swiftlang/swift <- open github.com/swiftlang/swift
    go to www.youtube.com <- open YouTube
    go to www.netflix.com <- go to Netflix | open the Netflix website
    go to mail.google.com <- open Gmail
    google: banana bread <- search for banana bread | search for "banana bread"
    google: best hiking trails <- google best hiking trails
    wikipedia: Ada Lovelace <- look up Ada Lovelace on Wikipedia
    youtube: lofi beats <- search YouTube for lofi beats
    amazon: desk lamps <- search for desk lamps on Amazon
    directions: Halifax Airport <- directions to Halifax Airport
    directions: Quebec City from Montreal <- directions from Montreal to Quebec City
    google: cats in Safari <- open Safari and search for cats
    go to youtube.com in Google Chrome <- open Chrome and go to youtube.com
    youtube: cats <- open YouTube and search for cats
    It’s 4:32 PM. <- what time is it | what time is it right now | tell me the time | what is the time | what time is it now
    It’s 4:32 PM. <- do you know what time it is | show me the time | time
    It’s 6:32 AM on Tuesday in Tokyo. <- what's the time in Tokyo
    It’s Monday, December 21, 2026. <- what's the date | what day is it today | what's today's date | what is today's date
    It’s Monday, December 21, 2026. <- what day is today | today's date | what's the day today | date
    December 25, 2026 is a Friday. <- what day is December 25 | what day is Friday
    Christmas is in 4 days, on a Friday. <- how long until Christmas
    July 1, 2027 is in 192 days (27 weeks and 3 days), on a Thursday. <- how many days until July 1
    Your battery is at 83%, with about 5 hours and 25 minutes left. <- battery | how much battery do I have left
    Your battery is at 83%, with about 5 hours and 25 minutes left. <- what's my battery at | battery level
    Your battery is at 83%, with about 5 hours and 25 minutes left. <- how much battery is left | what's my battery
    You have 212 GB free of 995 GB. <- how much free space do I have | how much storage do I have left | disk space
    You have 212 GB free of 995 GB. <- how much disk space do I have
    15% of 80 = 12. <- what's 15% of 80
    12 × 8 = 96. <- what is 12 times 8
    2 + 2 = 4. <- 2+2 | what is two plus two
    (3 + 4) × 2 = 14. <- (3 + 4) * 2
    √144 = 12. <- square root of 144
    5² = 25. <- 5 squared
    2^10 = 1,024. <- 2 to the power of 10 | what's 2 to the 10th power | 2 to the 10th power
    10 ÷ 3 ≈ 3.3333. <- 10 divided by 3 | what's 10 divided by 3
    1 inch is 2.54 centimeters. <- how many centimeters in an inch
    5 miles is 8.05 kilometers. <- 5 miles in km | how far is 5 miles in km
    72°F is 22.22°C. <- 72 fahrenheit in celsius
    10 pounds is 4.54 kilograms. <- convert 10 pounds to kilograms
    Heads. <- flip a coin | heads or tails | flip a coin please | toss a coin
    You rolled a 1. <- roll a dice | roll a die | roll a d20
    You rolled 1 and 1: 2 in all. <- roll two dice
    I pick 1. <- pick a number between 1 and 10 | random number between 1 and 100 | give me a random number
    I pick 1. <- pick a number from 1 to 5 | random number
    timer 300 <- set a timer for 5 minutes | 5 minute timer | remind me in 5 minutes | timer 5 minutes
    timer 1200: check the oven <- remind me in 20 minutes to check the oven | remind me to check the oven in 20 minutes
    timer cancel <- cancel the timer | stop the timer | delete the timer | cancel my timer
    wingsuit newConversation <- new conversation | start a new conversation | clear this conversation
    wingsuit newConversation <- clear the conversation with Claude
    wingsuit settings <- open Wingsuit settings | open your settings | show your settings | go to Wingsuit settings
    wingsuit mode answer <- switch to just answer | just answer mode | use just answer mode
    wingsuit hideChat <- hide the chat | hide Wingsuit | hide yourself | hide chat | close the chat | close Wingsuit
    wingsuit stop <- stop | wait, stop | stop please | stop that | never mind | stop it | cancel that | arrête | arrête ça
    wingsuit stop <- annule | cancel | wait
    quit Spotify <- quit Spotify
    quit Safari <- close Safari | close out of Safari
    hide Safari <- hide Safari
    open Slack <- switch to Slack | take me to Slack | pull up Slack
    open Visual Studio Code <- open VS Code
    open Discord <- open disc cord | fire up Discord | ok open Discord now
    open Calendar <- open calender | bring up my calendar | I'd like you to open Calendar
    open Adobe Photoshop 2026 <- open Photoshop | open photo shop
    open RobloxStudio <- open Roblox Studio
    open Roblox <- open Roblox
    open Microsoft Teams <- open teams
    open System Settings <- open settings | open system preferences | open my Mac's settings
    open Calculator <- Could you open up the calculator app please
    open App Store <- launch the App Store | open app store | open the app store app | go to the app store
    open App Store <- Hey Wingsuit open the App Store
    open Steam <- start Steam | start up Steam
    open Google Chrome <- switch over to Chrome | open Google Chrome | let's open Chrome
    open Notes <- go to my notes | open the Notes app | open the app Notes | would you kindly open Notes | focus on Notes
    open Notes <- open Notes right now | Um, open Notes | open "Notes"
    open Microsoft Word <- open Microsoft Word | open Word
    open Microsoft Excel <- open excel for me please
    open Microsoft PowerPoint + open Microsoft Excel <- open PowerPoint and Excel
    open Messages <- open iMessage | go over to Messages | open messages
    open WhatsApp <- open What's App | open Whats App | open What’s App
    open the browser <- open the browser | open my browser | open a browser | open the internet
    open Terminal <- open the terminal | run Terminal
    open Activity Monitor <- open task manager | open Activity Monitor
    go to www.google.com <- open google
    go to docs.google.com/document <- open Google Docs
    go to drive.google.com <- open Google Drive
    go to chatgpt.com <- open ChatGPT | open chat GPT
    open Claude <- open Claude
    go to x.com <- open Twitter | open X.com | go to X
    go to www.facebook.com + go to www.instagram.com <- open Facebook and Instagram
    go to reddit.com/r/macapps <- open reddit.com/r/macapps
    go to news.ycombinator.com <- go to https://news.ycombinator.com | open Hacker News
    go to apple.com <- visit apple.com
    go to www.nytimes.com <- open the New York Times
    go to www.theweathernetwork.com <- open the weather network
    go to www.amazon.ca <- open amazon
    go to amazon.ca <- go to amazon.ca
    go to www.amazon.ca in Safari <- open amazon in Safari
    go to www.youtube.com in a new tab <- open YouTube in a new tab | open a new tab and go to YouTube
    go to www.youtube.com in a new tab <- go to YouTube in a new tab
    open Safari + open Mail + sound mute <- open Safari then open Mail then mute
    open Slack + open Discord + open Microsoft Teams <- open Slack, Discord and Teams
    quit Microsoft Word + quit Microsoft Excel <- close Word and Excel
    quit Google Chrome + quit Slack <- quit Chrome and Slack
    quit Steam <- exit Steam | get out of Steam
    hide Discord <- hide Discord
    hideOthers this app <- hide all other apps | hide everything else | hide the others
    hide this app <- hide this app
    quit this app <- quit this app | close this app
    sound down bit <- can you turn it down a little | lower the volume a bit
    sound down <- it's too loud | decrease the volume | volume down | quieter | turn it down | the volume is too loud
    sound down <- turn it back down
    sound to 40 <- volume at 40 | volume to 40 percent
    sound to 25 <- put the volume at 25%
    sound to 80 <- turn the volume up to 80
    sound up by 10 <- turn the volume up 10% | turn it up by 10
    sound up by 20 <- raise the volume by 20 percent
    sound to 0 <- turn it all the way down | volume to zero | volume zero
    media previous <- go back a song | play the previous song | play that song again | previous song | restart the song
    brightness to 40 <- brightness 40%
    brightness to 100 <- max brightness | turn the brightness all the way up | set the brightness to 100% | full brightness
    brightness to 100 <- turn the brightness to max | brightness max
    dark mode switch <- toggle dark mode
    window rightHalf <- put the window on the right side of the screen | right half | put this window on the right
    window rightHalf <- snap window right
    window topLeft <- move the window to the top left corner | put the window in the top left
    window topRight <- top right quarter
    page newPrivateWindow <- open an incognito window | open a private window | new incognito window | go incognito
    page newWindow <- new window | open a new window
    page closeTab <- close the tab | close this tab | close tab
    page previousTab <- previous tab | go back to the previous tab
    page zoom out bit <- zoom out a bit
    page zoomReset <- reset the zoom | actual size
    page forward <- go forward | forward
    page scroll up <- scroll up
    page pageUp <- page up
    page cut <- cut | cut this
    page find <- find on this page | find in page
    settings Network <- open network settings
    settings Privacy & Security <- open privacy settings
    settings Displays <- open the display preferences | display settings
    settings Battery <- show me the battery settings
    settings Notifications <- open notification settings
    settings Wallpaper <- open wallpaper settings
    settings Software Update <- open software update settings | open software update
    settings Printers & Scanners <- open printer settings
    folder applications <- open the applications folder
    folder home <- open my home folder
    folder music <- open the music folder
    folder pictures <- open pictures
    folder recents <- open recents
    It’s 9:32 PM in London. <- what time is it in London
    It’s 4:32 PM in New York. <- what's the time in New York right now | time in New York
    It’s 10:32 PM in Paris. <- time in Paris | what time is it in Paris, France
    It’s 2:32 PM in Vancouver. <- what time is it in Vancouver, Canada
    It’s 1:32 PM in Los Angeles. <- what time is it in L.A.
    Tomorrow is Tuesday, December 22, 2026. <- what's tomorrow's date | what day is it tomorrow
    July 4, 2027 is a Sunday. <- what day of the week is July 4th
    Christmas is on Friday, December 25, 2026, in 4 days. <- what day is Christmas | what day does Christmas fall on
    Christmas is on Friday, December 25, 2026, in 4 days. <- when is Christmas
    Easter is on Sunday, March 28, 2027, in 97 days. <- when is Easter
    Thanksgiving is on Monday, October 11, 2027, in 294 days. <- when is Thanksgiving
    Halloween is in 314 days (44 weeks and 6 days), on a Sunday. <- how many days until Halloween
    5:00 PM is in 28 minutes. <- how long until 5 pm
    Midnight is in 7 hours and 28 minutes. <- how long until midnight
    January 1 was 354 days (50 weeks and 4 days) ago. <- how many days since January 1
    Summer starts in 182 days (26 weeks). <- how many weeks until summer | how long until summer
    The weekend is in 5 days. <- how many days until the weekend | how long until the weekend
    No, it’s running on its battery (83%). <- is my mac charging | is my laptop plugged in
    20% off 50 = 40. <- what's 20% off 50
    20 is 25% of 80. <- 20 is what percent of 80 | what percent of 80 is 20
    Half of 90 = 45. <- what's half of 90 | half of 90
    A third of 60 = 20. <- what's a third of 60
    7 × 8 = 56. <- what is 7 x 8
    1,234 + 5,678 = 6,912. <- what's 1,234 plus 5,678
    12.5 × 4 = 50. <- 12.5 * 4
    100 + 15% = 115. <- 100 + 15%
    3³ = 27. <- what's 3 cubed
    ∛27 = 3. <- cube root of 27
    9 × 9 = 81. <- what is nine times nine
    25 × 4 = 100. <- what's twenty five times four | calculate 25 * 4
    100 ÷ 8 = 12.5. <- divide 100 by 8
    5 + 7 = 12. <- add 5 and 7
    45 − 18 = 27. <- how much is 45 minus 18
    √2 ≈ 1.4142. <- what's the square root of 2
    1 mile is 5,280 feet. <- how many feet are in a mile
    1 cup is 8 fluid ounces. <- how many ounces are in a cup
    6 feet is 182.9 centimeters. <- 6 feet in cm
    5 feet 10 inches is 177.8 centimeters. <- 5 foot 10 in cm
    100 kilometers is 62.14 miles. <- convert 100 km to miles
    350°F is 176.7°C. <- 350 f to c
    20°C is 68°F. <- what's 20 celsius in fahrenheit
    1 pound is 453.6 grams. <- how many grams in a pound
    2 cups is 473.2 milliliters. <- 2 cups in ml
    60 miles per hour is 96.56 kilometers per hour. <- 60 mph in km/h
    500 megabytes is 0.5 gigabytes. <- 500 mb in gb
    You rolled 1, 1 and 1: 3 in all. <- roll 3 dice
    timer 600 <- set a 10 minute timer | set a timer for ten minutes
    timer 45 <- timer for 45 seconds
    timer 5400 <- start a timer for an hour and a half
    timer 5400: the laundry <- set a timer for 1 hour 30 minutes for the laundry
    timer 1800 <- set a timer for half an hour | remind me in half an hour
    timer 3600: call Mom <- remind me in an hour to call Mom
    timer 1200 <- wake me up in 20 minutes | put on a timer for 20 minutes
    wingsuit settings voice <- open Wingsuit's voice settings
    wingsuit settings privacy <- open the privacy settings of Wingsuit
    wingsuit history <- open Wingsuit history | show my past requests | open your history | your history
    wingsuit mode guide <- switch to show me how
    wingsuit mode act <- switch to do it for me mode | switch back to do it for me
    wingsuit showChat <- open Wingsuit | open the chat | open wingsuit
    google: solar eclipse dates <- search the web for solar eclipse dates
    google: "pull request" etiquette <- search for "pull request" etiquette
    images: red pandas <- google images of red pandas | search for pictures of red pandas
    amazon: a USB-C cable <- search Amazon for a USB-C cable | search for a USB-C cable on Amazon
    youtube: lofi music <- find lofi music on YouTube
    github: swift concurrency <- look up swift concurrency on GitHub
    reddit: best mechanical keyboard <- search Reddit for best mechanical keyboard
    maps: coffee shops <- search for coffee shops on Google Maps
    spotify: Daft Punk <- search for Daft Punk on Spotify | open Spotify and search for Daft Punk
    directions: the CN Tower <- get directions to the CN Tower
    directions: 123 Main Street, Halifax <- give me directions to 123 Main Street, Halifax
    directions: Toronto from Ottawa <- directions to Toronto from Ottawa
    youtube: how to tie a tie <- search for how to tie a tie on YouTube
    google: cats in Google Chrome <- search for cats in Chrome
    wikipedia: Alan Turing <- open the Wikipedia page for Alan Turing
    open Photos <- I want to open Photos
    open Mail <- just open Mail
    open Blender <- please launch Blender
    open Minecraft <- load up Minecraft
    open Google Chrome + open Safari + open Notes + open Mail + open Slack <- open Chrome, Safari, Notes, Mail and Slack
    open Find My <- open Find My
    open QuickTime Player <- open QuickTime
    open GitHub Desktop <- open GitHub Desktop | open git hub desktop
    open Microsoft PowerPoint <- open power point
    open 1Password <- open one password | open 1Password
    open zoom.us <- open Zoom
    open Microsoft Teams + open zoom.us <- open Teams and Zoom
    open Keynote + open Numbers <- open Keynote and Numbers
    open Calculator + open Calendar <- open the calculator and the calendar
    quit Microsoft Teams + quit zoom.us <- quit Teams and Zoom
    quit Discord <- exit out of Discord
    hide Slack + hide Discord <- hide Slack and Discord
    go to www.bbc.com <- open BBC | go to the BBC
    go to www.cnn.com <- open CNN
    go to stackoverflow.com <- open Stack Overflow
    go to www.twitch.tv <- open Twitch
    go to www.tiktok.com <- open TikTok
    go to www.instagram.com <- open Instagram
    go to www.linkedin.com <- open LinkedIn
    go to outlook.live.com <- open Outlook
    go to www.canva.com <- open Canva
    go to www.khanacademy.org <- open Khan Academy
    go to www.wikipedia.org <- go to Wikipedia
    go to google.com/maps <- go to google.com/maps
    go to www.target.com <- go to target | go to the target website
    go to target.com <- visit target.com
    go to wikipedia.org <- open wikipedia dot org
    go to http://localhost:3000 <- go to localhost:3000
    go to www.youtube.com + go to www.netflix.com + go to mail.google.com <- open YouTube, Netflix and Gmail
    google: the best pizza in Montreal <- search Google for the best pizza in Montreal
    google: tide times <- do a Google search for tide times
    google: bike repair <- search online for bike repair
    google: swift result builders <- web search for swift result builders
    google: the Eiffel Tower <- search up the Eiffel Tower
    youtube: how to fold a fitted sheet <- look up how to fold a fitted sheet on YouTube
    wikipedia: black holes <- search Wikipedia for black holes
    ebay: vintage lamps <- search eBay for vintage lamps
    imdb: Dune <- search IMDb for Dune
    netflix: documentaries <- search Netflix for documentaries
    maps: coffee <- search Google Maps for coffee
    etsy: mugs <- search Etsy for mugs
    ebay: running shoes <- search for running shoes on eBay
    images: sunsets <- search images for sunsets
    directions: Ottawa <- show me directions to Ottawa
    directions: Quebec City <- driving directions to Quebec City
    directions: the airport <- directions to the airport on Google Maps
    youtube: rock climbing videos <- find rock climbing videos on YouTube
    google: cats in Firefox <- open Firefox and search for cats
    go to example.com in Safari <- open Safari and go to example.com
    google: cats in a new tab <- open a new tab and search for cats
    folder movies <- open my movies folder
    folder documents + folder downloads <- open the documents folder and the downloads folder
    folder downloads + folder documents <- open downloads and documents
    settings Keyboard <- open keyboard shortcut settings | keyboard shortcuts settings
    settings Mouse <- open mouse settings
    settings Trackpad <- open trackpad settings
    settings Accessibility <- open accessibility settings
    settings Screen Time <- open screen time settings | open Screen Time
    settings Date & Time <- open date and time settings
    settings Camera <- open camera settings
    settings Microphone <- open microphone settings
    settings Screen Recording <- open screen recording settings
    settings Siri <- open siri settings
    settings Desktop & Dock <- open dock settings
    settings Control Center <- open control center settings
    sound up lot <- raise the volume a lot | much louder | way louder
    sound to 15 <- set the volume at 15
    sound to 60 <- make the volume 60
    sound to 45 <- change the volume to 45 percent
    sound up by 5 <- volume up 5
    sound to 90 <- volume up to 90
    sound to 70 <- turn it up to 70
    brightness down bit <- turn down the brightness a little
    brightness up by 20 <- raise the brightness by 20
    brightness to 25 <- brightness to 25
    brightness to 0 <- brightness all the way down
    window topHalf <- top half
    window bottomHalf <- bottom half
    page tab 1 <- first tab
    page tab 9 <- go to the last tab
    page zoom out <- zoom out
    page zoom in lot <- zoom in a lot
    page scroll down lot <- scroll down a lot
    page scroll up bit <- scroll up a little
    It’s 1:32 PM in California. <- what time is it in California
    It’s 10:32 PM in Berlin. <- what time is it in Berlin right now
    It’s 3:02 AM on Tuesday in Mumbai. <- what time is it in Mumbai
    It’s 1:32 PM, Pacific time. <- what time is it in PST | Pacific time
    Yesterday was Sunday, December 20, 2026. <- what day was yesterday
    April 1, 2027 is a Thursday. <- what day is April 1st
    Halloween is on Sunday, October 31, 2027, in 314 days. <- what day of the week is Halloween
    January 1, 2027 is a Friday. <- what day will January 1, 2027 be
    Easter is in 97 days (13 weeks and 6 days), on a Sunday. <- how many days till Easter
    New Year’s Day is in 11 days, on a Friday. <- how long until New Year's
    New Year’s Eve is in 10 days, on a Thursday. <- how many days until New Year's Eve
    9:30 AM tomorrow is in 16 hours and 58 minutes. <- how long until 9:30 am
    July 1 was 173 days (24 weeks and 5 days) ago. <- how many days since July 1, 2026
    144 ÷ 12 = 12. <- compute 144 / 12
    7 × 6 = 42. <- how much is 7 times 6
    9² = 81. <- what's 9 squared
    2³ = 8. <- what's 2 cubed
    5 + 3 = 8. <- 5 + 3 = | 5 plus 3 equals
    20% of 250 = 50. <- what's 20% of 250 | 20 percent of 250
    30% off 90 = 63. <- 30% off 90
    Two thirds of 90 = 60. <- what's two thirds of 90
    A quarter of 80 = 20. <- what's a quarter of 80
    6 × 7 = 42. <- multiply 6 by 7
    12 − 5 = 7. <- subtract 5 from 12
    50 is 25% of 200. <- 50 is what percentage of 200 | what percentage is 50 of 200
    −4 × 3 = −12. <- negative 4 times 3
    10 kilometers is 6.21 miles. <- 10 km to miles | how many miles is 10 km
    100 centimeters is 39.37 inches. <- 100 cm in inches
    2 meters is 6.56 feet (6′ 7″). <- how many feet are in 2 meters
    1.5 liters is 6.34 cups. <- 1.5 liters in cups
    3 tablespoons is 9 teaspoons. <- 3 tablespoons in teaspoons
    180 pounds is 81.65 kilograms. <- 180 pounds in kg
    75 kilograms is 165.3 pounds. <- 75 kg in pounds
    1 pound is 16 ounces. <- how many ounces in a pound
    100°C is 212°F. <- 100 c in f
    30°C is 86°F. <- convert 30 celsius to fahrenheit
    2 hours is 120 minutes. <- 2 hours in minutes | how many minutes in 2 hours
    1 gigabyte is 1,000 megabytes. <- 1 gb in mb | how many MB in a GB
    1 mile is 1.61 kilometers. <- one mile in km
    10 stone is 63.5 kilograms. <- 10 stone in kg
    90 degrees is 1.57 radians. <- 90 degrees in radians
    You rolled 1, 1, 1 and 1: 4 in all. <- roll four dice
    timer 90 <- set a timer for 90 seconds
    timer 120 <- 2 minute timer
    timer 3600 <- start a 1 hour timer
    timer 300: the tea <- set a timer for 5 minutes for the tea
    timer 600: the laundry is done <- remind me in 10 minutes that the laundry is done
    wingsuit settings memory <- open Wingsuit memory settings
    Friday is December 25, 2026, in 4 days. <- when is Friday
    The weekend starts on Saturday, December 26, 2026, in 5 days. <- when is the weekend
    Summer starts around June 21, 2027, in 182 days. <- when is summer
    December 25 is a Friday, in 4 days. <- when is December 25
    The end of the month is Thursday, December 31, 2026, in 10 days. <- when is the end of the month
    Noon tomorrow is in 19 hours and 28 minutes. <- how long until noon
    go to github.com/Swiftlang/Swift <- open GitHub.com/Swiftlang/Swift
    December 21 is today! <- how many days until December 21
    February 29, 2028 is in 435 days (62 weeks and 1 day), on a Tuesday. <- how many days until February 29
    no answer <- what day is February 30
    July 1, 1867 was a Monday. <- what day was July 1 1867
    January 1, 2030 is a Tuesday. <- what day is January 1 2030
    Christmas was 361 days (51 weeks and 4 days) ago. <- how long since Christmas
    Mother’s Day is in 139 days (19 weeks and 6 days), on a Sunday. <- how many days until Mother's Day
    Canada Day is on Thursday, July 1, 2027, in 192 days. <- when is Canada Day
    Victoria Day is on Monday, May 24, 2027, in 154 days. <- when's Victoria Day
    It’s 3:02 AM on Tuesday in Kolkata. <- time in Kolkata
    It’s 8:32 AM on Tuesday in Sydney. <- what time is it in Sydney
    It’s 4:32 PM, Eastern time. <- what time is it in Eastern time
    It’s 9:32 PM, UTC. <- UTC time
    1 ÷ 3 ≈ 0.3333. <- what's 1/3
    10 ÷ 4 = 2.5. <- what's 10/4
    √16 = 4. <- what's sqrt 16
    0.1 + 0.2 = 0.3. <- what's 0.1 + 0.2
    −5 + 3 = −2. <- what's minus 5 plus 3 | -5 + 3
    100 − 15% = 85. <- 100 - 15%
    15% of $80 = $12. <- what is 15 percent of 80 dollars | what's 15% of 80 dollars
    18% of $45 = $8.10. <- what's 18% tip on $45
    18% of $45.50 = $8.19. <- 18% of $45.50 | 18% tip on $45.50
    50% off 80 = 40. <- what's 50% off 80
    7 + 5 × 2 = 17. <- what is 7 plus 5 times 2
    1.5 + 1.5 = 3. <- what's 1,5 + 1,5
    1,000 + 500 = 1,500. <- 1 000 + 500
    100 + 50 = 150. <- what's a hundred plus fifty
    Three quarters of 80 = 60. <- three quarters of 80
    Twice 45 = 90. <- what's double 45
    Three times 7 = 21. <- triple 7
    6 feet is 72 inches. <- how many inches in 6 feet
    1 liter is 4.23 cups. <- how many cups in a liter
    178 centimeters is 5.84 feet (5′ 10″). <- how tall is 178 cm in feet | 178 cm in feet
    98.6°F is 37°C. <- 98.6 F in C
    −40°C is −40°F. <- -40 C in F | minus 40 c to f
    0°C is 273.2 kelvins. <- 0 celsius in kelvin
    It’s 1:32 PM in Portland. <- what time is it in Portland, Oregon
    It’s 6:32 AM on Tuesday in Osaka. <- what time is it in Osaka
    It’s 1:32 AM on Tuesday in the UAE. <- what time is it in the UAE
    It’s 9:32 PM in Britain. <- what time is it in Great Britain
    It’s 10:32 PM in the Netherlands. <- what time is it in Holland
    $20 + $5 = $25. <- $20 + $5
    $20 × 3 = $60. <- $20 times 3
    $100 ÷ 4 = $25. <- $100 divided by 4
    $100 ÷ $4 = 25. <- $100 divided by $4
    $12.50 + $3 = $15.50. <- 12,50 $ + 3 $
    3^4 = 81. <- 3 to the fourth power
    10^6 = 1,000,000. <- 10 to the power of 6
    √(16) + 2 = 6. <- sqrt(16) + 2
    √81 = 9. <- square root 81
    −10°C is 14°F. <- -10 celsius in fahrenheit
    90 minutes is 1.5 hours. <- how long is 90 minutes in hours
    123,456,789 × 987,654 = 121,932,591,483,006. <- 123456789 * 987654
    0.1 × 3 = 0.3. <- 0.1 * 3
    1 ÷ 3 × 3 ≈ 1. <- 1 / 3 * 3
    (1 + 2) × (3 + 4) = 21. <- (1 + 2) * (3 + 4)
    22 ÷ 7 ≈ 3.1429. <- 22 / 7
    1,234,567.891234 + 1 = 1,234,568.891234. <- 1234567.891234 + 1
    2^40 = 1,099,511,627,776. <- 2^40
    5 − 8 = −3. <- what's 5 - 8
    8 − 5 − 3 = 0. <- 8 - 5 - 3
    2 + 3 × 4 − 6 ÷ 2 = 11. <- 2 + 3 * 4 - 6 / 2
    50% of 50% of 100 = 25. <- 50 percent of 50 percent of 100
    quit Claude <- quit Claude
    open Claude + sound mute <- open Claude and mute
    google: C# <- search for C#
    google: C++ <- search for C++
    google: Disney+ <- search for Disney+
    google: etiquette "pull request" <- search for etiquette "pull request"
    1 gallon is 128 fluid ounces. <- how many oz in a gallon
    8 fluid ounces is 236.6 milliliters. <- 8 ounces in ml
    8 ounces is 226.8 grams. <- 8 ounces in grams
    6 feet 2 inches is 188 centimeters. <- 6 feet 2 inches in cm
    1.78 meters is 5.84 feet (5′ 10″). <- 1.78 m in feet
    100 meters is 328.1 feet. <- 100 m in feet
    google: recettes de tourtière <- google recettes de tourtière
    50 + 15% = 57.5. <- 50 plus 15 %
    media nextIfPlaying <- next | skip | play the next episode | next episode | next one | skip this | skip this episode
    media previousIfPlaying <- previous | previous episode
    google: salt and pepper <- search for salt and pepper
    google: how to copy and paste on a Mac <- search for how to copy and paste on a Mac
    google: cats + open Safari <- search for cats and open Safari
    google: how to add a bevel in Blender <- search for how to add a bevel in Blender
    google: Harry and Meghan <- google Harry and Meghan
    open Music <- open my music | open music
    go to app.box.com <- go to Box
    100 − 37 = 63. <- 100 - 37 | 100 minus 37 | what's 100-37
    24 ÷ 6 = 4. <- 24 / 6
    open Safari + window leftHalf <- put Safari on the left half of the screen | put Safari on the left
    open Notes + window rightHalf <- move Notes to the right half
    sound up + brightness down <- turn the volume up and the brightness down
    sound mute + display lock <- mute and lock the screen
    1 day is 1,440 minutes. <- how many minutes in a day
    3 hours is 10,800 seconds. <- how many seconds are in 3 hours
    1 hour is 60 minutes. <- an hour in minutes
    open Finder <- open Finder
    go to youtube.com <- open youtube dot com
    open Safari + open Notes <- open Safari, please, and also Notes | open safari open notes
    go to icloud.com <- go to icloud.com
    go to www.icloud.com <- go to iCloud
    youtube: lo-fi beats in Safari <- can you open up safari and go to youtube and search for lo-fi beats
    go to mail.google.com in Google Chrome <- open chrome go to gmail | open Chrome, go to Gmail
    sound down + media pause <- turn the volume down and pause the music
    media pause + display lock <- pause the music and lock my screen
    open Notes + window leftHalf <- open Notes and put it on the left half
    sound mute + display off <- mute and turn off the display
    sound to 20 + brightness to 50 <- set volume to 20 and brightness to 50 | set the volume to 20 and the brightness to 50
    sound to 20 + brightness to 50 + dark mode on <- volume 20, brightness 50, dark mode
    open Slack + quit Discord <- open Slack and quit Discord
    quit Discord + open Slack + open Spotify <- quit Discord and open Slack and Spotify
    quit Safari + quit Google Chrome + open Notes <- close Safari and Chrome and open Notes
    open Safari + go to example.com in a new tab <- open Safari then new tab then go to example.com
    system screenshot + folder downloads <- take a screenshot and open Downloads
    It’s 4:32 PM. + It’s Monday, December 21, 2026. <- what time is it and what's the date
    It’s Monday, December 21, 2026. + It’s 4:32 PM. <- what's the date and time
    open Calculator + 15 × 4 = 60. <- open the calculator and calculate 15 times 4
    15 × 4 + 10% = 66. <- what's 15 times 4 plus 10 percent
    timer 600: call Sam and Anna <- remind me in 10 minutes to call Sam and Anna
    timer 600: call Sam + open Safari <- remind me in 10 minutes to call Sam and then open Safari
    timer 600 + media play <- set a timer for 10 minutes and play some music
    open Finder + folder downloads <- open Finder and go to Downloads | open Finder and open Downloads
    open System Settings + settings Wi-Fi <- open System Settings and go to Wi-Fi
    open Safari + page scroll down <- switch to Safari and scroll down
    open Safari + page refresh <- switch to Safari and refresh
    open Safari + page closeTab <- go back to Safari and close the tab
    open Safari + open Safari <- open safari and open safari
    open Safari + window full screen on <- make Safari full screen
    open Safari + window maximized <- maximize Safari
    sound to 20 <- turn it down to 20
    go to www.youtube.com in Safari <- open safari go to youtube
    open Notes + quit Safari <- open Notes close Safari
    open Safari + sound up <- open Safari turn the volume up
    google: how to open Safari <- search for how to open Safari
    go to mail.google.com + open Slack <- go to Gmail open Slack
    brightness down + sound up <- turn the brightness down turn the volume up
    go to www.netflix.com in Safari <- I want you to open Safari go to Netflix
    google: how to open a jar <- google how to open a jar
    google: open source licenses <- google open source licenses
    google: Safari extensions <- google Safari extensions
    sound up + media next <- turn it up play the next song
    open Weather + open Safari <- show me the weather open Safari
    timer 300 + open Safari <- set a timer for 5 minutes open Safari
    media next + sound up <- next song and turn it up
    open Preview <- open Preview | launch Preview | switch to Preview | open the Preview app | show me the Preview app
    open Shortcuts <- open Shortcuts | launch the Shortcuts app
    open Books + open Preview <- open Books and Preview
    quit Preview <- quit Preview | close the Preview app
    quit Microsoft Word <- close Word | quit Word | get out of Word
    quit Terminal <- quit Terminal
    open Calendar <- switch to the calendar | show me my calendar | open the calendar | go to my calendar
    open Messages <- open the messages | show me my messages
    open Weather <- show me the weather | go to the weather
    open Calculator <- show me the calculator | launch the calculator
    quit Calculator <- close the calculator
    open Spotify <- open my Spotify | go back to the Spotify app
    quit Discord <- close my Discord | close the Discord
    open Find My <- switch to Find My | open Find My please
    folder pictures <- show me my pictures | open the pictures folder | go to the pictures folder
    folder downloads <- show me the downloads | open the downloads
    folder documents <- show my documents
    go to www.theguardian.com <- go to the Guardian | visit The Guardian
    go to www.lemonde.fr <- open Le Monde | go to Le Monde
    go to www.ledevoir.com <- open Le Devoir | go to the Le Devoir website
    go to chat.mistral.ai <- open Le Chat
    go to www.apple.com <- open Apple | go to Apple | go to the Apple website
    go to app.box.com in Safari <- open Box in Safari
    go to www.google.com/maps <- Google Maps | google maps please | open Google Maps | open the Google Maps website
    go to docs.google.com/document <- Google Docs
    go to translate.google.com <- Google Translate
    open Google Chrome <- Google Chrome
    google: the best photo editor <- search for the best photo editor
    google: how to move a file to another folder <- search for how to move a file to another folder
    google: how to find a word in a document <- search for how to find a word in a document
    google: the budget file <- search the web for the budget file
    google: games on Mac <- search for games on Mac
    google: the best app for drawing <- search for the best app for drawing
    google: how to build a computer <- search for how to build a computer
    google: best way to build a computer <- search for best way to build a computer
    google: the meaning of the word ubiquitous <- search for the meaning of the word ubiquitous
    google: covid-19 symptoms <- search for covid-19 symptoms
    directions: the airport <- directions to get to the airport | directions to go to the airport
    directions: post office <- directions to post office
    timer cancel <- cancel my reminder | cancel the reminders
    page undo + page undo <- undo, undo | undo undo | Undo. Undo.
    page undo + page undo + page undo <- undo, undo, undo | undo undo undo
    page redo + page redo <- redo, redo
    sound up + sound up <- louder louder | louder, louder
    page back + page back <- back, back
    page undo <- undo the last thing | undo the last one
    page top <- take me to the very top of the page | go to the beginning of the document | go to the beginning
    page bottom <- go to the end | all the way to the bottom
    system screenshot <- take a screenshot of the entire screen | screenshot of everything | a screenshot please
    open Safari + sound to 50 <- open Safari et mets le volume à 50
    system screenshotArea <- take a screenshot of a portion of the screen | screenshot part of the screen
    Friday was 3 days ago. <- how many days since Friday | how long since Friday | how long ago was Friday
    Monday was 7 days ago. <- how many days since Monday
    The weekend ended 1 day ago. <- how long since the weekend
    The end of last month was 21 days (3 weeks) ago. <- how long since the end of the month
    Easter was 260 days (37 weeks and 1 day) ago. <- how many days since Easter
    Halloween was on Saturday, October 31, 2026, 51 days ago. <- what day was Halloween
    Christmas was on Thursday, December 25, 2025, 361 days ago. <- what day was Christmas
    Thanksgiving was on Monday, October 12, 2026, 70 days ago. <- what day was Thanksgiving
    July 4, 2026 was a Saturday. <- what day was July 4 | what day of the week was July 4th
    Friday was December 18, 2026, 3 days ago. <- what day was Friday
    5:30 PM is in 58 minutes. <- how long until 5:30 | how long until 5:30 pm | how long until 17:30
    9:30 PM is in 4 hours and 58 minutes. <- how long until 9:30
    5:30 AM tomorrow is in 12 hours and 58 minutes. <- how long until 05:30 | how long until 5:30 am
    Midnight is in 7 hours and 28 minutes. <- how long until 12:00
    Midnight is in 448 minutes (7 hours and 28 minutes). <- how many minutes until midnight
    Christmas is in about 79 hours. <- how many hours until Christmas
    Christmas is in about 4,768 minutes. <- how many minutes until Christmas
    Halloween is in 10 months and 10 days (314 days), on a Sunday. <- how many months until Halloween
    New Year’s Day is in 11 days (1 week and 4 days), on a Friday. <- how many weeks until New Year's
    5 × −3 = −15. <- 5*-3 | 5 * -3 | 5 x -3 | 5 x - 3 | 5 times -3
    10 ÷ −2 = −5. <- what's 10/-2 | what's 10 / - 2
    2^−2 = 0.25. <- 2^-2 | 2 to the power of -2
    5 + −3 = 2. <- 5+-3
    5 − −3 = 8. <- 5 - -3 | what's 5--3
    −$5 + $3 = −$2. <- -$5 + $3
    25% of −80 = −20. <- what's 25% of -80
    5² − 3² = 16. <- 5²-3²
    1,125 × 8 = 9,000. <- 1,125 x 8 | what's 1,125 times 8
    500 cal is 2,092 joules. <- 500 cal in joules
    2 kcal is 8,368 joules. <- 2 kcal in joules | how many joules in 2 kilocalories
    3 cups is 0.7098 liters. <- 3 cups in l
    It’s 1:32 PM in Los Angeles. <- what time is it in LA | time in LA
    open Safari + sound mute <- open Safari - then mute | open Safari — mute | open Safari -- then mute
    timer 300 <- set a 5-minute timer | 5-minute timer
    """#

    /// Understood in French, and answered in French.
    static let french = #"""
    Pâques tombe le dimanche 28 mars 2027, dans 97 jours. <- quand est Pâques
    Noël tombe le vendredi 25 décembre 2026, dans 4 jours. <- c'est quand Noël | quel jour tombe Noël ?
    La fin de semaine commence le samedi 26 décembre 2026, dans 5 jours. <- quand est la fin de semaine
    Il reste 7 heures et 28 minutes avant minuit. <- combien de temps avant minuit
    L’été commence dans 182 jours (26 semaines). <- combien de jours avant l'été
    Non, le Mac est sur batterie (83 %). <- est-ce que mon Mac se charge
    La moitié de 90 = 45. <- la moitié de 90
    Les dés donnent 1, 1 et 1, soit 3 en tout. <- lance trois dés
    Il est 22:32 à Paris. <- quelle heure est-il à Paris
    Il est 06:32 mardi au Japon. <- quelle heure est-il au Japon
    Il est 06:32 mardi à Osaka. <- quelle heure est-il à Osaka
    Il est 16:32 en Ontario. <- quelle heure est-il en Ontario
    15 % de 80 $ = 12 $. <- 15 % de 80 $
    180 centimètres, c’est 5,91 pieds (5′ 11″). <- 180 cm en pieds
    5 pieds et 10 pouces, c’est 177,8 centimètres. <- 5 pieds 10 pouces en cm
    hideOthers this app <- cache les autres apps
    quit this app <- quitte cette application
    5² = 25. <- 5 au carré
    1 tasse, c’est 8 onces liquides. <- combien d'onces dans une tasse
    open Safari <- ouvre Safari | Ouvre Safari, s'il te plaît. | peux-tu ouvrir Safari ? | ouvre-moi Safari | ouvrez Safari
    open Safari <- ouvrir Safari | reviens à Safari
    open Spotify <- est-ce que tu peux m'ouvrir Spotify | démarre Spotify
    open Discord <- je veux que tu ouvres Discord
    open Calendar <- ouvre le calendrier
    open System Settings <- ouvre les réglages
    open Notes + open Safari <- ouvre Notes et Safari
    open Spotify + sound to 30 <- ouvre Spotify et mets le volume à 30
    open Calculator <- lance la calculatrice
    quit Safari <- ferme Safari
    quit Spotify <- quitte Spotify
    hide Safari <- cache Safari | masque Safari
    sound up <- monte le son | augmente le volume | monte encore le son | plus fort | encore plus fort
    sound up bit <- monte le son un peu | un peu plus fort | augmente un peu le volume
    sound down <- baisse le volume | diminue le son | moins fort | c'est trop fort
    sound to 30 <- mets le son à 30 %
    sound to 50 <- mets le volume à cinquante pour cent
    sound up by 10 <- monte le volume de 10 %
    sound to 60 <- monte le volume à 60
    sound mute <- coupe le son | coupe le volume | mets le son en sourdine
    sound unmute <- remets le son | rallume le son | réactive le son
    sound to 100 <- le son à fond | mets le volume au max
    media next <- chanson suivante | passe à la chanson suivante | passe cette chanson | mets la chanson suivante
    media next <- piste suivante | change de chanson | saute cette chanson
    media pause <- mets la musique en pause | mets en pause | arrête la musique | mets pause | mets la vidéo en pause
    media pause <- arrête la vidéo
    media play <- mets de la musique | reprends la lecture | lecture
    brightness down <- baisse la luminosité | rends l'écran plus sombre
    brightness to 50 <- luminosité à 50 %
    dark mode on <- mode sombre | passe en mode sombre | mets le mode sombre | active le mode sombre
    dark mode off <- désactive le mode sombre | mode clair | passe en mode clair | enlève le mode sombre
    display lock <- verrouille l'écran | barre l'écran | verrouille le Mac | verrouille mon ordinateur
    display off <- éteins l'écran | éteins le moniteur
    display screenSaver <- lance l'économiseur d'écran | mets l'économiseur d'écran
    window close <- ferme cette fenêtre
    page closeTab <- ferme l'onglet | ferme cet onglet
    page newTab <- ouvre un nouvel onglet | nouvel onglet
    page reopenTab <- rouvre le dernier onglet fermé
    page nextTab <- onglet suivant
    window full screen on <- plein écran | mets en plein écran | passe en plein écran
    window full screen off <- quitte le plein écran | sors du plein écran
    window leftHalf <- mets la fenêtre à gauche | fenêtre à gauche
    window rightHalf <- mets la fenêtre sur la moitié droite de l'écran | mets la fenêtre à droite
    window maximized <- agrandis la fenêtre | maximise la fenêtre
    window nextDisplay <- mets la fenêtre sur l'autre écran | déplace la fenêtre sur le deuxième écran
    page zoom in <- zoome | agrandis le texte
    page zoom out <- dézoome | zoom arrière
    page refresh <- actualise la page | rafraîchis | recharge la page
    page back <- reviens en arrière | page précédente | retour
    page scroll down <- descends | fais défiler vers le bas
    page scroll down bit <- descends un peu
    page top <- va tout en haut de la page
    page copy <- copie ça | copie | copie le texte
    page paste <- colle | colle ici
    page selectAll <- sélectionne tout | tout sélectionner
    page undo <- annule la dernière action
    page save <- enregistre | sauvegarde | enregistre le document
    page print <- imprime la page | imprime | imprime ce document
    system showDesktop <- montre le bureau | montre-moi le bureau
    system screenshot <- fais une capture d'écran | prends une capture d'écran | capture d'écran | une capture d'écran | un screenshot
    sound to 50 <- volume à 50 | le volume à 50 | son à 50 %
    sound to 100 <- volume au maximum
    open Safari + window full screen on <- ouvre Safari et full screen
    open Safari + page refresh <- ouvre Safari et actualise | ouvre Safari puis recharge
    system screenshotArea <- fais une capture d'écran d'une zone | capture d'une partie de l'écran
    system screenshotPanel <- enregistre l'écran | filme l'écran
    settings Sound <- ouvre les réglages du son | ouvre les préférences du son | les réglages du son
    settings Wi-Fi <- ouvre les réglages Wi-Fi | réglages Wi-Fi
    settings Bluetooth <- ouvre le Bluetooth
    settings Privacy & Security <- va dans les réglages de confidentialité
    folder downloads <- ouvre les téléchargements | montre mes téléchargements
    folder documents <- ouvre le dossier Documents | ouvre mes documents
    folder trash <- ouvre la corbeille
    folder pictures <- ouvre mes images | ouvre le dossier Images
    go to www.youtube.com <- va sur YouTube
    go to example.com <- va sur example.com
    go to www.youtube.com in Google Chrome <- ouvre YouTube dans Chrome
    google: des recettes de crêpes <- cherche des recettes de crêpes
    youtube: des chats <- cherche des chats sur YouTube
    amazon: une lampe de bureau <- cherche sur Amazon une lampe de bureau
    google: les ours polaires <- fais une recherche sur les ours polaires
    wikipedia: Ada Lovelace <- cherche Ada Lovelace sur Wikipédia
    directions: l'aéroport de Montréal <- itinéraire vers l'aéroport de Montréal
    directions: Montréal from Québec <- itinéraire de Québec à Montréal
    Il est 16:32. <- quelle heure est-il ? | heure | il est quelle heure | dis-moi l'heure | montre-moi l'heure
    Il est 06:32 mardi à Tokyo. <- il est quelle heure à Tokyo ?
    On est le lundi 21 décembre 2026. <- quel jour on est ? | quelle est la date d'aujourd'hui ? | c'est quel jour aujourd'hui
    On est le lundi 21 décembre 2026. <- quelle date on est | montre-moi la date | la date
    Noël, c’est dans 4 jours, un vendredi. <- combien de jours avant Noël ? | combien de dodos avant Noël
    Pâques, c’est dans 97 jours (13 semaines et 6 jours), un dimanche. <- dans combien de temps est Pâques
    La batterie est à 83 %, soit environ 5 heures et 25 minutes. <- il me reste combien de batterie | batterie
    La batterie est à 83 %, soit environ 5 heures et 25 minutes. <- niveau de batterie | combien il me reste de batterie
    La batterie est à 83 %, soit environ 5 heures et 25 minutes. <- montre-moi le niveau de la batterie | ma batterie
    Il reste 212 Go libres sur 995 Go. <- combien d'espace disque il me reste | combien d'espace il me reste | espace disque
    12 × 8 = 96. <- combien font 12 fois 8
    15 % de 80 = 12. <- c'est quoi 15 % de 80
    √144 = 12. <- racine carrée de 144
    1 pouce, c’est 2,54 centimètres. <- combien de centimètres dans un pouce
    5 milles, c’est 8,05 kilomètres. <- 5 miles en kilomètres
    10 livres, c’est 4,54 kilogrammes. <- 10 livres en kilos
    Pile. <- pile ou face | tire à pile ou face
    Le dé donne 1. <- lance un dé
    Les dés donnent 1 et 1, soit 2 en tout. <- lance deux dés
    Je choisis 1. <- choisis un nombre entre 1 et 10 | choisis un nombre au hasard | donne-moi un chiffre entre 1 et 6
    timer 300 <- mets un minuteur de 5 minutes
    timer 600 <- minuteur 10 minutes | minuterie de 10 minutes
    timer 5400 <- mets une minuterie d'une heure et demie | mets une minuterie de 1 heure 30
    timer 1200: vérifier le four <- rappelle-moi dans 20 minutes de vérifier le four
    timer 1800: sortir le chien <- rappelle-moi de sortir le chien dans une demi-heure
    timer cancel <- annule le minuteur | arrête la minuterie
    wingsuit newConversation <- nouvelle conversation | commence une nouvelle conversation
    wingsuit settings <- ouvre tes réglages
    open Discord + open Slack <- lance Discord et Slack
    open App Store <- ouvre l'App Store
    open Notes <- ouvre l'application Notes | montre-moi mes notes | va dans Notes
    open Microsoft Word <- ouvre Word s'il vous plaît
    open Microsoft Excel <- pourrais-tu ouvrir Excel
    open Mail <- pouvez-vous ouvrir Mail
    open Photos <- j'aimerais ouvrir Photos | affiche mes photos
    open the browser <- ouvre le navigateur
    open Weather <- ouvre la météo
    open Messages <- ouvre les messages
    open Terminal <- ouvre le terminal
    open Preview <- ouvre Aperçu | lance l'app Aperçu | ouvre l'application Preview
    open Activity Monitor <- ouvre le moniteur d'activité
    open Maps <- ouvre Plans
    open Music <- ouvre la musique
    open Google Chrome <- passe à Chrome
    quit Microsoft Word + quit Microsoft Excel <- ferme Word et Excel
    quit Discord <- quitte Discord s'il te plaît
    go to www.netflix.com <- ouvre Netflix
    go to mail.google.com <- va sur Gmail
    go to ici.radio-canada.ca <- ouvre Radio-Canada | va sur le site de Radio-Canada
    go to www.lapresse.ca <- ouvre La Presse
    go to www.facebook.com + go to www.instagram.com <- ouvre Facebook et Instagram
    go to wikipedia.org <- visite wikipedia.org
    go to amazon.ca in Safari <- ouvre amazon.ca dans Safari
    google: la météo à Québec <- cherche la météo à Québec
    google: les horaires des trains Montréal Toronto <- cherche les horaires des trains Montréal Toronto
    google: des vols pour Paris <- recherche des vols pour Paris
    google: les aurores boréales <- fais une recherche Google sur les aurores boréales
    youtube: des vidéos de chats <- cherche des vidéos de chats sur YouTube
    images: pandas roux <- cherche des images de pandas roux
    wikipedia: Marie Curie <- cherche sur Wikipédia Marie Curie
    amazon: un livre <- cherche un livre sur Amazon
    directions: le Stade olympique <- itinéraire pour le Stade olympique
    directions: Ottawa <- itinéraire vers Ottawa
    directions: le Vieux-Port <- donne-moi l'itinéraire vers le Vieux-Port
    folder applications <- ouvre le dossier applications
    folder iCloudDrive <- ouvre iCloud Drive
    settings Battery <- ouvre les réglages de la batterie
    settings Keyboard <- ouvre les réglages du clavier
    settings Displays <- ouvre les réglages d'affichage
    settings Notifications <- ouvre les paramètres de notifications
    sound down by 10 <- baisse le son de 10 %
    sound to 20 <- baisse le son à 20 %
    sound down lot <- baisse beaucoup le son | beaucoup moins fort
    sound to 40 <- son à 40
    media previous <- morceau précédent | remets la chanson précédente
    media nextIfPlaying <- suivante
    brightness up <- augmente la luminosité | plus de luminosité | l'écran plus clair
    brightness down bit <- baisse un peu la luminosité
    brightness to 100 <- luminosité au maximum
    brightness to 70 <- mets la luminosité à 70 %
    window minimize <- réduis la fenêtre
    window centered <- centre la fenêtre
    page newWindow <- nouvelle fenêtre | ouvre une nouvelle fenêtre
    page newPrivateWindow <- fenêtre privée | ouvre une fenêtre de navigation privée
    page previousTab <- onglet précédent
    page tab 3 <- onglet 3
    page tab 2 <- va à l'onglet 2 | deuxième onglet
    page forward <- avance
    page scroll up <- remonte | fais défiler la page vers le haut
    page scroll up bit <- remonte un peu
    page scroll down lot <- descends beaucoup
    page bottom <- va en bas de la page | va tout en bas
    page zoomReset <- zoom normal
    page cut <- coupe ça
    page redo <- rétablis
    page find <- cherche dans la page
    system missionControl <- affiche toutes les fenêtres
    system apps <- montre toutes les apps
    system spotlight <- ouvre Spotlight
    system emoji <- ouvre les emojis
    Il est 21:32 à Londres. <- quelle heure il est à Londres
    Demain, on sera le mardi 22 décembre 2026. <- on est quel jour demain
    Le 25 décembre 2026 est un vendredi. <- le 25 décembre tombe quel jour
    Le 1er janvier 2027 est un vendredi. <- quel jour est le 1er janvier 2027
    L’Halloween, c’est dans 314 jours (44 semaines et 6 jours), un dimanche. <- combien de jours avant l'Halloween
    Il reste 28 minutes avant 17:00. <- combien de temps avant 17 h
    Il reste 19 heures et 28 minutes avant midi demain. <- combien de temps avant midi
    Le 1er janvier, c’était il y a 354 jours (50 semaines et 4 jours). <- combien de jours depuis le 1er janvier
    7 × 8 = 56. <- combien fait 7 fois 8
    12 × 12 = 144. <- 12 fois 12
    100 ÷ 8 = 12,5. <- 100 divisé par 8
    45 − 18 = 27. <- 45 moins 18
    2 + 2 = 4. <- combien font deux plus deux
    20 % de rabais sur 50 = 40. <- 20 % de rabais sur 50
    2^10 = 1 024. <- 2 puissance 10
    Le tiers de 60 = 20. <- le tiers de 60
    72 °F, c’est 22,22 °C. <- 72 fahrenheit en celsius
    100 kilomètres, c’est 62,14 milles. <- 100 kilomètres en milles
    2 tasses, c’est 473,2 millilitres. <- 2 tasses en ml
    5 livres, c’est 2,27 kilogrammes. <- convertis 5 livres en kilogrammes
    timer 45 <- mets un minuteur de 45 secondes
    timer 300: les pâtes <- minuteur 5 minutes pour les pâtes
    timer 1200 <- réveille-moi dans 20 minutes
    timer 600: appeler Sam <- rappelle-moi d'appeler Sam dans 10 minutes
    wingsuit history <- ouvre ton historique
    wingsuit hideChat <- cache Wingsuit
    wingsuit settings voice <- ouvre tes réglages de voix
    settings Screen Time <- ouvre temps d'écran
    go to www.youtube.com in Safari <- ouvre Safari va sur YouTube
    open Calendar <- va dans mon agenda | ouvre mon agenda | passe au calendrier | montre-moi mon calendrier | lance le calendrier
    open Notes <- affiche mes notes | ouvre les notes
    open Weather <- montre-moi la météo
    open Spotify <- ouvre le Spotify | montre-moi mon Spotify
    open Photos <- montre-moi mes photos | ouvre les photos
    quit Discord <- ferme le Discord
    folder pictures <- montre-moi mes images | affiche le dossier Images
    folder downloads <- affiche les téléchargements
    go to www.lapresse.ca <- va sur La Presse | ouvre le site de La Presse
    go to www.ledevoir.com <- va sur le site du Devoir | ouvre le site Le Devoir
    go to www.lemonde.fr <- ouvre le site du Monde | va sur le site Le Monde
    go to www.lefigaro.fr <- ouvre Le Figaro
    go to www.liberation.fr <- ouvre Libération
    go to www.theverge.com <- ouvre The Verge
    go to www.google.com/maps <- ouvre Google Maps | va sur Google Maps
    directions: l'aéroport <- itinéraire pour aller à l'aéroport | itinéraire vers l'aéroport
    google: le prix de l'essence <- cherche le prix de l'essence
    google: comment supprimer un fichier <- cherche comment supprimer un fichier
    display off <- éteins l'écran là | éteins l'écran, là
    media pause <- arrête la musique, là | éteins la musique | ferme la musique | arrête le podcast
    media playVideo <- reprends la vidéo | relance le podcast
    page undo <- annule la dernière modification
    page scroll down <- défile vers le bas | défile
    wingsuit newConversation <- efface cette conversation | oublie cette conversation
    Vendredi, c’était il y a 3 jours. <- combien de jours depuis vendredi
    La fin de semaine s’est terminée il y a 1 jour. <- combien de temps depuis la fin de semaine
    L’Halloween tombait le samedi 31 octobre 2026, il y a 51 jours. <- quel jour était l'Halloween
    Le 4 juillet 2026 était un samedi. <- quel jour était le 4 juillet
    Il reste 12 heures et 58 minutes avant 05:30 demain. <- combien de temps avant 5 h 30 | combien de temps avant 5:30
    Il reste 58 minutes avant 17:30. <- combien de temps avant 17 h 30
    Noël, c’est dans environ 79 heures. <- combien d'heures avant Noël
    L’Halloween, c’est dans 10 mois et 10 jours (314 jours), un dimanche. <- combien de mois avant l'Halloween
    1,125 × 8 = 9. <- 1,125 fois 8 | combien font 1,125 fois 8
    1,25 kilogramme, c’est 2,76 livres. <- 1,250 kg en livres
    2 téraoctets, c’est 2 000 gigaoctets. <- 2 to en go
    10 ÷ 4 = 2,5. <- combien font 10 sur 4
    2,5 × −3 = −7,5. <- 2,5 fois -3
    1 000 gigaoctets, c’est 1 téraoctet. <- 1000 go en to
    """#

    /// Understood only when it was said, as recognition writes short commands wrong at times.
    static let misheard = #"""
    media pauseIfPlaying <- cause | Cause. | cause!
    sound mute <- nude | Nude. | muted | Muted.
    page newTab <- open the new tab | Open the new tab. | open a new time | Open the new time.
    """#

    /// For Claude, also when it was said: what begins like those, or has them in it.
    static let notMisheard = #"""
    Cause? | cause I said so | because | 'cause it is late | the cause | root cause | cause of death | cause and effect | causes | play cause
    nudes | a nude painting | the nude | nude lipstick | is it muted | muted colors | why is it muted | he muted me | unmuted
    open the new tab page | open the new tabs | is the new tab open | open a new time zone | open the new times | a new time
    open the time | for | fall | call | paws | meet | moot | news
    """#

    /// For Claude: near misses, things only Claude can do, and words that are no request at all.
    static let forClaude = #"""
    open the letter from Anna | play chess for me | close the deal email | what time is my meeting | open the message | last tab
    settings for the keyboard | open Chrome, Safari, Notes, Mail, Slack and Discord | open X Code | open visual studio
    open iCloud | open screenshots folder | open login items | pause Spotify | last song | lock | left side
    bottom right corner | center | a quarter of 80 | roll two d6 | set a tea timer | open history | when is the fête nationale
    what day is the 25th | 10/4 | what's 2^100 | what's 5! | what's 1e5 + 1 | how much is two and two | what's 12 dozen
    how many km in a marathon | how many days in a year | how many weeks in a year | 3 pm in Tokyo | convert 20 dollars to euros
    20 USD in CAD | what time is it in London, Ontario | what time is it in Paris, Texas | what's $5 times $3
    5 euros + 3 dollars | -5 miles in km | 99999999 * 99999999 | 2^60 | 100 / 0 | 10% + 5% | what's 15% of 15% | 17 mod 5
    no thanks | open a new window and go to YouTube | google #wingsuit | 5'10" in cm
    tell me in 5 minutes about the French Revolution | close the app | ouvre la lettre d'Anna | joue aux échecs pour moi
    ferme le courriel | à quelle heure est ma réunion | ouvre la porte | va te coucher | supprime le fichier | vide la corbeille
    éteins l'ordinateur | redémarre le Mac | je voudrais que vous ouvriez Mail | reviens en haut
    combien de pieds dans un mille | passe en mode juste répondre | mets un minuteur | quelle heure est la réunion
    quel temps fait-il | ouvre le courriel de Sam | ouvre le dernier document | ouvre le premier lien
    ouvre un nouveau document | envoie un message à Sam | écris un courriel | réponds à Sam | ferme tout
    ferme toutes les fenêtres | ferme la porte | ferme les yeux | quitte tout | supprime cette photo | éteins les lumières
    redémarre | installe Spotify | achète ça | va chercher le courrier | va à la page 5 | va à la page suivante | va à la ligne
    passe à la suite | passe à table | mets la table | mets ça dans mon calendrier | monte la garde | monte une vidéo
    baisse les bras | coupe la vidéo en deux | coupe le micro | cherche mes clés | cherche le fichier budget
    cherche dans mes courriels | cherche ça | trouve une recette de crêpes | trouve un bon resto
    cherche des vols pour Paris et réserve le moins cher | ouvre Safari et achète une lampe | montre-moi comment ouvrir Safari
    montre-moi le chemin | montre-moi ce fichier | affiche la barre latérale | lance le jeu | lance le téléchargement
    lance l'enregistrement | démarre l'appel | joue du jazz | joue une chanson de Daft Punk | mets une chanson triste
    mets un film | rappelle-moi demain d'appeler Sam | rappelle-moi le nom de ce film | rappelle Sam
    copie ce fichier sur le bureau | colle ça dans Notes | annule la réunion | annule mon abonnement | annule la commande
    traduis ce texte | résume cette page | quel est le meilleur téléphone | quelle est la capitale du Japon
    combien coûte un billet pour Paris | combien de personnes vivent au Canada | à quoi sert le mode sombre | n'ouvre pas Safari
    est-ce que Safari est ouvert | ne monte pas le son | open mail and tell John hi | open a new document | open the last email
    start the car | start the meeting | go to the store | go to sleep | go to bed | go home | turn it off | turn on the lights
    mute John | mute this conversation | next week | next steps | lock the door | show me how to lock the screen
    close all windows | close all tabs | copy this to Notes | paste it in the email | save this as PDF | print two copies
    find the file | search | search for | volume of a sphere with radius 3 | 30 | 5 minutes | call mom on FaceTime
    text John that I'm late | open it | open up | restart | shut down | turn off the computer | sleep | delete this
    empty the trash | open the trash and empty it | remind me to call mom at 5 | remind me to take out the trash
    what's 5 plus the number of days in March | what day is my birthday | how long until the meeting
    how long until my birthday | time to go | calculator | flip the table | Safari | open source software | open AI
    launch the missiles | start again | start over | close the door | switch to French | go back to what you were doing
    back up my Mac | play it again | pause for a second | undo the last thing you did | open the first result
    what is the square root of all evil | force quit Safari | quit everything | quit all apps | log out | restart the Mac
    install Spotify | send an email to Sam | buy this | don't open Safari | do not open Safari | should I open Safari or Chrome
    can I open Safari on two displays | open Safari and book me a flight | open Safari and then go to my bank
    search for cats and send the best one to Sam | search for how to cut and paste | search for cut and paste
    search my email for the invoice | search for the invoice in Mail | search for my passport | search for it | google it
    open Safari and Notes side by side | open Photos and pick the best one | open Spotify and play Daft Punk
    open Spotify and play | open reminder | open the window | open my mail | open my email | open the box | open target
    is it dark mode | why is dark mode on | what's dark mode | set the volume to 200 | set the volume | set a timer | timer
    set a timer for 3 days | 555-1234 | 24/7 | 12/25 | 2026-12-21 | 9-5 | what's 10 divided by 0 | email sam@example.com
    open report.pdf | open notes.txt | open Safari.app | open readme.md | play some jazz | open Safari in full screen
    close tab 3 | go to 5 | scroll down until you see the price | page 5 | go to page 5 | turn the volume up and down
    lock the screen and mute | open Notes and type hello | write a note in Notes | switch to the other window | hide this
    hide everything | show my calendar for tomorrow | what's on my calendar | what's the weather | how many days are in March
    quit Finder | close the Finder window | quit Wingsuit | hey | hello | thanks | yes | ok
    open the App Store and update everything | update all my apps | settings | open Safari settings | turn off wifi
    turn on bluetooth | turn on do not disturb | open and close | Open Safari and. | What's on my screen?
    Find a banana bread recipe | Show me how to turn on Dark Mode | Email Sam that I'll be ten minutes late
    Reply to Sam that I'm running late | Search my mail for the hotel booking | Find a banana bread recipe and open the best one
    Now save it to my reading list | Go through the photos in my Downloads folder and put the ski ones in a new folder
    Open the last PDF I downloaded | Open the document I was working on yesterday | Open the link in this email
    Open the first link | Open the second result | Open the file called budget | Open a chat with Sam
    Open my last conversation | Open a new email | Open a new note | Open the menu | Open the File menu | Open the door app
    Open the folder with my taxes | Open the project folder | Open the game | Open the settings for this app
    Open Safari preferences | Open Chrome settings | Open the sidebar | Open my bank | Open my calendar for next week
    Open Slack and message Sam | Open Word and write a letter | Open Notes and make a list | Open Spotify and play my playlist
    Open YouTube and play the first video | Open Netflix and continue watching my show | Close the popup | Close the dialog
    Close the ad | Close the sidebar | Close everything except Safari | Close the other tabs | Close the first tab | Close this
    Close it | Quit the game | Quit without saving | Click the blue button | Click on Send | Click Next | Press enter
    Press the button | Type hello world | Type my address | Select the first paragraph | Select all the emails from Sam
    Select all files | Copy the first line | Copy the link | Copy the title of this page | Paste it below
    Paste this into Notes | Undo everything you did | Scroll down to the comments | Scroll to the bottom and click next
    Scroll until you find the price | Go to the next page | Go to the previous page | Go to the last page
    Go back to the homepage | Go back two pages | Go to my profile | Go to the settings page | Go to the inbox | Go to line 20
    Go to the third paragraph | Go to the next slide | Next slide | Previous slide | Next question | Play this video
    Play the first song | Play Bohemian Rhapsody | Play something relaxing | Play the video at double speed | Play chess
    Pause my subscription | Stop the download | Stop recording | Stop sharing my screen | Resume the download
    Turn on the flashlight | Turn on airplane mode | Turn on wifi | Turn off notifications | Turn on captions
    Turn up the brightness of this photo | Turn the page | Turn this into a table | Make it bigger | Make this text bold
    Make the image brighter | Make the font bigger | Make the background darker | Make a new folder called Taxes
    Zoom in on the chart | Zoom into the map | Zoom out so I can see everything | Refresh the data
    Save the picture to my desktop | Save this file as report | Save and close | Save and quit | Print the first page
    Print this in color | Find the cheapest flight to Paris | Find my phone | Find a good restaurant near me
    Find and replace foo with bar | Look up this word | Look up flights to Paris | Look up the weather | Look at this
    Search for flights to Paris and book the cheapest | Search for the best laptop and add it to my cart
    Search this page for the word total | Search for emails from Sam | Search for the file named budget
    Search in Finder for my resume | Search the document for typos | Show me the calendar for next week
    Show me my unread emails | Show me the difference | Show me pictures of my dog | Show hidden files | Show the ruler
    Hide the ruler | Hide the sidebar | Hide my desktop icons | Hide the toolbar | Lock the file | Lock this note
    Lock my account | Take a screenshot and send it to Sam | Take a screenshot of the window | Take a note | Take a picture
    Take me to the beginning of the video | Record a voice memo | Start a new project | Start the download
    Start a call with Mom | Start the game | Start my day | Start coding | Run the tests | Run this script | Run the program
    Launch my website | Switch to my other account | Switch to the German keyboard | Switch accounts
    Switch to a different song | Move the file to Documents | Move this to the left | Move the meeting to 3 pm
    Move the window a bit | Move it down | Set my status to away | Set the wallpaper to a mountain | Set the title to hello
    Set the font size to 30 | Set the price to 50 | Set a reminder for tomorrow at 9 | Set an alarm for 7 am
    Set volume of the second track to 50 | Change the wallpaper | Change my password | Change the language | Change the title
    Delete the last sentence | Remove the background | Remind me tomorrow to call Mom | Remind me about the meeting
    Remind me in the morning | Remind me when I get home | What does this mean | What is this | What app is this
    What's this song | What's the capital of France | What's the best laptop | What is 5G | What is Python | What's 1Password
    What's the difference between 5 and 6 | What is the time complexity of quicksort | What's the time signature of this song
    What's the date of the French revolution | What day did World War 2 end | What day is the meeting | What's my IP address
    What's the temperature | What's in the news today | What's new | What's the volume of a cube | What's the volume
    How many people live in Canada | How many calories in a banana | How many ounces of gold | How many days until I'm 18
    How much is a flight to Paris | How much does a car cost | How long is the flight to Paris | How long will it take
    How long until the battery is full | How do I open Safari | How do I take a screenshot | How do I change the volume
    When is the next bus | When is my flight | When is dinner | When does the store close | Is Safari open
    Is my mac up to date | Can you see my screen | Can you help me | Can you write a poem | Translate this to French
    Translate volume up into French | Summarize this page | Explain dark mode | Write an email about the volume
    Write "open Safari" in the chat | Tell me about Tokyo | Tell me a joke | Tell me the time complexity
    Tell Sam to open Safari | Ask Sam what time it is | Remember that I use Chrome | I use Safari | I opened Safari
    I like dark mode | I can't open Safari | Safari won't open | My volume is broken | The sound doesn't work | Fix the sound
    Fix my wifi | Why is the volume so low | Where are my downloads | Where is Safari | Which browser is best | Order a pizza
    Buy the first one | Book a table for two | Pay the bill | Install Blender | Update Safari | Uninstall Spotify
    Delete Spotify | Empty my trash | Restart Safari | Restart my computer | Shut down my Mac | Log me out | Sign out
    Sign in to GitHub | Force close Word | Send it | Post it | Share my screen | Share this with Sam | Call Sam | FaceTime Mom
    Message Sam that dinner is at 7 | Open Messages and text Sam I'm late | Turn off my Mac | Turn off my computer in 10 minutes
    Put my Mac to sleep | Put on a movie | Put the file in the trash | Put this in my calendar | Mute the tab
    Mute notifications | Mute the third participant | Unmute me | Mute my mic | Mute everyone | Volume up the second track
    Skip the intro | Skip ad | Skip to the end | Skip 10 seconds | Rewind 10 seconds | Fast forward | Full screen the video
    Make the video full screen | Maximize my profits | Minimize the risk | Center the text | Center this image
    Center the heading | Align left | Left align this | Copy that file to my desktop | Bigger | Smaller | Darker blue | More
    Less | Again | Do it again | Continue | Go on | Go ahead | Go | Yes please | No thanks | Do the first one | The second one
    Safari please | Chrome | 5 | Red | I want to open a restaurant | I want to go to Paris | I want to go to the gym
    I need to go to the bathroom | Let's go to the beach | Let's play a game | Let's start | Open the pod bay doors
    Open sesame | Open a bottle of wine | Open the curtains | Open Pandora's box | Open an account | Open an issue on GitHub
    Open a pull request | Open the terminal and run ls | Open terminal in this folder | Open the image in Photoshop
    Open this in Chrome | Open this page in Safari | Open the PDF in Preview
    Open youtube and search for cats and play the first one | Go to youtube and find a video about cats
    Go to amazon and buy a lamp | Go to google and search for cats and click the first result | Go to example.com and log in
    Visit my website | Visit Paris | open Anna's email | open the letter | open letter from the bank
    open the photo from yesterday | open my resume | open the last screenshot | open that link | open the attachment
    open the pod bay doors | open Safari on my phone | open Safari settings and turn off cookies | open the camera roll
    open the front door | open a file | open the file menu | open a ticket | open a support ticket | open up about your feelings
    open the notes from my meeting | open the notes for the meeting | open the calendar invite
    open the music video for Thriller | open the news about the election | open the maps of Europe
    open Mail and delete the first one | open Notes and write a poem | open Word and Excel files
    open Photoshop and remove the background | open my Spotify playlist | open Discord and call Sam
    start a timer when I say go | start the presentation | start from the beginning | start typing | launch the new version
    launch a website | run a backup | run 5 miles | switch to a new laptop | switch to the next speaker | switch it off
    go to my inbox | go to my last email | go to the first page | go to the next one | go to settings and turn on wifi
    go to amazon and find a lamp | go to the airport | go to Paris | go to school | go away | go up | show me a picture of a cat
    show me around | show me the money | show me what you can do | show me the last email | show all files | show all emails
    close the tab after saving | close the sale | close my account | close everything | close all apps | quit all the apps
    quit smoking | quit my job | exit the program | hide the evidence | hide my IP address | hide this window | hide the dock
    volume 11 of the manga | turn up the heat | turn up at 5 | turn down the offer | turn it into a song | turn off the TV
    turn on the TV | turn off my alarm | turn off the camera | raise the price to 50 | lower the price
    make it quieter in here please and thank you Sam | mute the call | play a game | play it | play this | play my playlist
    play the piano | play Taylor Swift | play the news | pause the game | pause the download | pause my music at 5
    stop my subscription | stop the car | stop talking to me like that | next Friday | next page | next chapter | skip breakfast
    previous version | brighter colors | darker blue | bright idea | dim sum near me | dark chocolate | dark mode for Slack
    is there a dark mode | lock the bathroom | lock it | minimize my taxes | minimize the risk of failure | maximize profits
    full screen TV | left | right | left or right | left side of the brain | center of the earth | top 10 movies
    top of the morning | bottom line | new york | new idea | new tab in Notes | new document | new email | new folder | new note
    close window 3 | zoom call with Sam | zoom meeting at 5 | refresh my memory | reload the gun | back pain | back up
    back to work | forward this email | forward the email to Sam | scroll down to the pricing | scroll to the comments
    scroll until the end of the reviews and read the last one | page 12 | copy this file | copy and paste this into Word
    copy the text from the image | copy my notes | cut the video | cut the grass | paste my address
    select all the photos from June | select a hotel | undo my last email | redo the kitchen | save the date | save money
    save it as a PDF | save this for later | find | find a job | find my keys | find Safari | find my friends
    find the photo of the dog | print my boarding pass | print 5 copies | screenshot this and send it to Sam
    take a screenshot and paste it in Notes | take a screenshot every minute | record a song | record my voice | emoji for happy
    spotlight on Canada | mission statement | what time does the game start | what time should I leave | what time is sunset
    what time is it on Mars | what time is dinner | what's the time difference between Paris and Tokyo
    what date is my appointment | what day is the concert | what day is it in the Hebrew calendar | how long until my flight
    how long until dinner | how long until the movie starts | how many days until payday | how long is the movie
    how long is a marathon | how much is a coffee | how much is 5 | how much is it | how much battery does an iPhone 17 have
    how many people are in the room | how many feet does a spider have | how many cups of coffee is too many
    how many days are in February | battery replacement cost | battery acid | free space heater | storage units near me
    what's 5 | what's 5 and | what's five guys | what's 12 monkeys about | what's 7 up | what's half past three | what is 9/11
    what's 24/7 support | what is 1984 about | what's 50 cent's real name | what is the meaning of 42 | what's 10 plus my age
    what's the square root of a negative number | 100 dollars in euros | $50 in CAD | 5 stars | 5 stars hotels in Paris | 3 days
    2 pizzas | 12:30 | 1/2 | 7-11 | 9 to 5 | 10-4 | 90210 | 416-555-0199 | flip the image | flip it | toss it | roll the credits
    roll back the changes | pick a color | pick a number | pick a restaurant between 5 and 10 dollars | random facts
    timer for the race | set a timer for the meeting | set the timer | set a timer for next Friday | set a timer and mute
    remind me | remind me later | remind me in a bit | remind me tomorrow | remind me at 5 pm to call Mom
    remind me every 5 minutes | remind me in 3 weeks to renew my passport | remind Sam in 5 minutes | cancel my order
    cancel the meeting | cancel my subscription | stop the timer app from launching | search my files | search for my keys
    search for files named budget | search for the email from Anna | search for flights and book one
    search for a laptop then buy it | search for lamps, compare them and pick one | search for this on Google | search for that
    search the page for cats and copy it | google my name | google translate this | google it for me | look up my balance
    look for the file | look it up | directions | directions for the medicine | directions to my hotel
    get directions and send them to Sam | amazon | youtube | youtube cats | netflix and chill | safari in Kenya
    spotify premium price | chrome vs safari | email | send | send it | send a message to Sam | call Mom | text Sam hello
    reply yes | post this | tweet this | buy it | buy a lamp on Amazon | pay my bill | order food | book a flight | delete it
    delete the file | delete everything | erase my disk | empty the bin | restart my Mac | reboot | shut it down
    log out of my account | sign out of iCloud | force quit | force quit Chrome | kill Safari | install the update
    update macOS | uninstall Chrome | download Chrome | reset my password | change my password | create an account
    format the drive | conversation starters | new conversation topic ideas | settings for my camera | history of France
    history | mode | chat with Sam | hide the chat with Sam | open the chat with Sam | do it | do it for me | show me how
    just answer | answer the phone | good morning | how are you | who are you | what can you do | tell me a story | thank you
    thanks a lot | sorry | no | nope | hmm | please | can you | hey wingsuit | wingsuit | and | open | close | set | turn | go
    show | ... | ? | open the wireless | open Safari and go to YouTube and play the first video
    open Safari and Notes and put them side by side | what's the time and the weather | play lofi on YouTube
    play some lofi music | watch cat videos on YouTube | go to the tab with YouTube | close this tab and the next one
    new tab, YouTube | open a private window and go to example.com | how much is 1200 divided by 12 and then times 3
    set two timers, one for 5 minutes and one for 10 | open Photos from last summer | open Maps and find a coffee shop
    open Maps and search for coffee | open Messages and search for Sam | open settings and turn on Bluetooth
    go to Safari and press play | okay google open Safari | siri open Safari | alexa volume up | open the app | open the website
    open an app | open some music | open two windows | full screen Safari | minimize Safari | hide the window
    close Safari's window | bigger window | make the window bigger | make it smaller | half screen | split screen
    put the window on the other side | swap windows | night mode | night shift | turn on night shift | do not disturb
    max out the brightness | lower it to 20 | raise it to 50 | up | down | higher | lower | much much louder
    how do I open Safari | never close Safari | open Safari mute | open YouTube play music | open the door close the window
    mute, next | start recording
    Google la | Google Ben | Google just | Google today | Google now | Google hey | Google bonjour | Google salut | Google bon
    run the code | run code | close the code | show me the code | show me a preview | show me the preview | open the preview
    open a preview | close the preview | close preview | hide preview | show preview | hide the preview | show me the stats
    close the console | open the console | show the console | open the plans | show me the plans | open Plans | open the agenda
    show me the word | open the word | close the word | open a word | show me the numbers | open the pages | show me the pages
    open the keynote | close the presentation | open the presentation | show me the presentation | show the parameters
    open studio | show me the studio | show me the salary | open my screenshots | show me the screenshots | show me the stages
    show me the sword | show the code | go to home | go to search | go to the games | go to games | go to the shortcuts
    show me the shortcuts | show me the tips | close the tips | open the games | open the books | open my books | show me the books
    open the mail | open my mails | open my mail app | open my music app | show me the messages | go to the messages
    show me the photos | go to the photos | show me the notes | hide the notes | hide the messages | close the messages
    close the notes | close my notes | close the terminal | hide the terminal | close terminal | go to the terminal | show me the contacts
    show terminal | go to terminal | go to settings | show settings | show preferences | va dans les réglages | affiche les réglages
    close the calendar | hide the calendar | close settings | close the settings | hide the settings | open the settings | show me the settings
    open the app settings | open app settings | show me the app settings | open the app's settings | open the app preview
    close the preferences | open a terminal | open a calculator | open a calendar | open a Safari | show me a calendar
    start screen sharing | start the screen sharing | stop the screen sharing | show me the home | close the home | open the home
    show me the phone | show the cursor | hide the cursor | open the box | hide the box | open the line | hide the line
    show me the pictures | show me the images | show me pictures | open the documents | show me the documents | go to the videos
    go to videos | show me the movies | open the pictures | open a folder | open a downloads folder | move the preview to the left
    move the code to the left half | put the word on the left | move the notes to the right | put the calendar on the left half
    bring the preview to the front | show me the apple | get me an apple | open an apple | get me an Uber | show me the medium
    go to the chat | go to chat | go to the chapters | go to the threads | go to the box | go to the target | go to my box
    open the marketplace | go to the marketplace | open the wiki | show me the wiki | go to the wiki | search the wiki for dragons
    open the classroom | show me the classroom | show me the kayak | show me the realtor | open a Google Doc | open the threads
    find the castle on the map | look for the boss on the wiki | open the calculater | close spotfy | quit calender | hide discorde
    open image captures | open the calender | open photo shoot | open calendars | open remainders | show calender
    open Safari and find | open Safari and find my | open Safari and search | open Safari and record | open Safari and draw
    mute the | mute my | unmute the | pause the | play the | play some | copy the | cut the | undo the | undo the last | undo last
    redo the | save the | save my | print the | print my | select all the | select all my | go back to the | go back to | go back to my
    go back a | go back to the last | go back to the previous | skip the | take a screenshot of the | take a screenshot of my
    take a screenshot of | take a screenshot of part | screenshot of the | turn off the | lock the | lock my | resume the | resume my
    scroll to the bottom of the | go to the top of the | go to the beginning of | minimize the | maximize my | refresh the
    reload my | full screen the | zoom in on the | hide the | open Safari and mute the | mute the please | what time is it in the
    turn the volume up to | set the volume to the | open the tab | open my tab | close a tab | close a window | print a page | save a document
    mute a | open a second tab | search for what's on the screen | search for what is on screen | search for what he said in the chat
    search for the budget file | search for the budget file from last year | search for the photo of the dog | search for Anna's email
    search for hello in the document | search for the word hello | search for hello on the page | search for the total on this page
    search for budget file | search for the invoice | search for the contract from the bank | search for the report on sales
    search for the wifi password | search for the error on the screen | search for hello in the text | look up hello in the document
    search for hello on screen | search for the best email from Sam | search for the best photo on my Mac
    what day was yesterday's meeting | what day was summer | how long since tomorrow | how many days since tomorrow
    how many joules in a calorie | how many calories in a banana | 200 calories in kilojoules | what's 5x-3 | 5x-3 | 5 plus 3, times 2
    volume - 50 | volume -5 | what's 5- 300 + 2 | what's 5 miles - 3 km
    clear the conversation | clear conversation | clear the conversation with Anna | start a new conversation with Anna
    open YouTube and play | play a podcast | play a video | play a song | play a movie | watch the video | no sound | there's no sound
    directions to bake a cake | give me directions to bake a cake | show me directions to assemble the desk | directions to make a paper plane
    delete my reminders | clear my reminders | delete the reminder | how many hours until my flight
    coupe le | coupe la | coupe le son de la | mets le | monte la | baisse le | copie le | copie la | colle le | annule la dernière | imprime la
    enregistre le | va en bas de la | fais une capture de la | fais une capture d'une partie | sélectionne tout le | verrouille le | éteins le
    fais défiler vers | défile vers | ouvre l' | ouvre le | ferme la | ouvre Safari et coupe le | montre-moi le | arrête la
    ouvre l'aperçu | montre-moi l'aperçu | ferme l'aperçu | montre le code | ouvre le code | ferme le code | lance le code | ouvre les plans
    montre-moi les plans | ouvre un aperçu | ouvre la présentation | démarre la présentation | ferme la présentation | ouvre le mail
    montre-moi les messages | affiche les photos | cache les messages | ferme les notes | ferme le terminal | ferme les réglages
    ouvre les réglages de l'app | ouvre les paramètres de l'application | ouvre une calculatrice | montre-moi les images | ouvre les documents
    va sur les vidéos | ouvre l'onglet | ferme une fenêtre | ouvre mon devoir | ouvre le devoir | montre-moi le devoir | montre-moi mon devoir
    montre-moi mon équipe | ouvre l'équipe | ouvre le poste | montre-moi le monde | ouvre le monde | ouvre mon monde | montre-moi un monde
    montre-moi la presse | ouvre ma presse | montre-moi le chat dans la photo | montre-moi un chat | ouvre un chat
    ferme la vidéo | coupe la vidéo | éteins la vidéo | mets une chanson | joue une vidéo | efface la conversation | efface conversation
    recherche le mot bonjour dans la page | cherche bonjour dans le document | cherche le fichier budget | cherche la photo du chien
    cherche ce qui est écrit à l'écran | cherche le contrat | cherche l'erreur sur l'écran | itinéraire pour faire un gâteau
    my date | my time | mon heure | coupe-moi | copie-moi | lecture notes | résume | résume ça | résume cette page | open Safari and capture | open Safari and copie | open Safari and coupe | capture and open Safari
    12,500 $ fois 2 | 1,459 $ fois 40 | 10 sur 10 | 120 over 80 | nice time | turkey time | reunion time
    cherche sur YouTube | cherche sur Google | cherche en ligne | recherche sur Internet | cherche dans Safari | fais une recherche sur YouTube
    do a search on YouTube
    the copy | the print | my copy | a copy | the save | the save file | the search page | the screenshot | the mute | the back | the next | the previous
    the undo | the scroll | the emoji | la copie | la coupe | le retour | la lecture | la sauvegarde | ma copie | la pause | coin | open Safari and the copy
    supprime mes rappels | efface mes rappels | combien de jours depuis demain | combien de calories dans une banane
    """#
}
