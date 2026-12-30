# Garmin/Wahoo Fit Files - Zwift Workout Files - Quick Look Extensions

This application includes / registers finder extensions to preview (thumbnails/gallery) Garmin / Wahoo Fit Files (activities, courses and workouts) as well as Zwift Workout Files in finder on MacOS.

## Sample Screenshots

### Tummbnails at small / larger sizes.
![Small icons](./Images/icons-small.png)
![Large activity icons](./Images/icons-large-activities.png)
![Large workout icons](./Images/icons-large-workouts.png)

### Gallery view.
![gallery](./Images/gallery-activities.png)
![gallery](./Images/gallery-workouts.png)

## Build / Registration

To build/register:
 -  clone repository
 -  open with xcode
 -  build
 -  run once
 -  exit the application

The application only needs to be run once to preform the actual registration.
Run from Xcode or ... \
```~/Library/Developer/Xcode/DerivedData/GFFQuickLook-.../Build/Products/Debug``` \
Replace '...' with what ever xcode generates for your build.

This version caches map snapshots to avoid too many simultaneous calls to Apple maps. \
As a result routes may not be perfectly centered on backgrounds.
The cache is located in ... \
```~/Library/Containers/<extension bundle ID>/Data/Library/Caches/MapSnapshots/``` \
To clear a cache, delete the PNG files inside the folder.


Note: As is, this app requires the entitlement \
`com.apple.security.temporary-exception.files.home-relative-path.read-only` \
and so can't be uploaded to AppStore. If you have a workaround do let me know.


If I make code changes I typically run the following commands:
```bash
killall QuickLookUIService
pkill -f GFFPreviewExtension
pkill -f GFFThumbnailExtension
qlmanage -r
qlmanage -r cache
killall Finder
```

Not sure if I know why 🤔

## System Settings

Control with 'System Settings/General/Login Items & Extensions/GFFQuickLook'

## Useful Terminal Commands:

### Show file content type
```
mdls -name kMDItemContentType ./2719359790_ACTIVITY.fit
mdls -name kMDItemContentType ./30-30s.zwo
```
After running ... \
&nbsp;&nbsp;&nbsp;&nbsp;`.fit` files should return `"mcs.gffquicklook.garmin-fit-file"` and \
&nbsp;&nbsp;&nbsp;&nbsp;`.zwo` files should return `"mcs.gffquicklook.zwift-workout-file"` \
for these extensions to work.

You may need to rebuild metadata for files to identify themselves correctly.
```
mdimport ./*.zwo
```
### Manage/ test  quick look entensions
```
qlmanage -r
qlmanage -r cache
```
```
qlmanage -p ./2719359790_ACTIVITY.fit
qlmanage -t ./2719359790_ACTIVITY.fit
```
### Remove / add extensions
```
pluginkit -r ~/Library/Developer/Xcode/DerivedData/GFFQuickLook-.../Build/Products/Debug/GFFQuickLook.app/Contents/PlugIns/QLPreviewProvider.appex
pluginkit -a ~/Library/Developer/Xcode/DerivedData/GFFQuickLook-.../Build/Products/Debug/GFFQuickLook.app/Contents/PlugIns/QLPreviewProvider.appex
pluginkit -r ~/Library/Developer/Xcode/DerivedData/GFFQuickLook-.../Build/Products/Debug/GFFQuickLook.app/Contents/PlugIns/QLThumbnailProvider.appex
pluginkit -a ~/Library/Developer/Xcode/DerivedData/GFFQuickLook-.../Build/Products/Debug/GFFQuickLook.app/Contents/PlugIns/QLThumbnailProvider.appex
```
### Restart quick look service / finder
```
killall QuickLookUIService
killall Finder
```
### Viewing Log
```bash
log stream --predicate 'subsystem == "mcs.gffquicklook"' --level debug
log show --last 2m --info --debug --predicate 'subsystem == "mcs.gffquicklook"'
```
