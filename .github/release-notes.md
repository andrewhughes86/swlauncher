**New in 0.6.2, for the Mac:** SOLIDWORKS no longer ends with "Assertion failed! … glu32" when it or an add-in draws a NURBS curve or surface. Wine has no code for those, so the update builds the original from Mesa. SOLIDWORKS should now also open in front of your other windows, and the Custom Properties tab should show up and take clicks.

**Record a problem** in SOLIDWORKS Setup opens SOLIDWORKS and records clicks and errors until you click **It went wrong**. If the GitHub tool `gh` is signed in on your Mac, the recording then goes to a secret gist of your own account; otherwise it stays in a folder on your Mac. The L in the icon is turned, on Linux too. To update, quit SOLIDWORKS and click **Check for updates** in SOLIDWORKS Setup. Versions before 0.6.1 do not have that button: paste the Terminal line below instead.

**New in 0.6.1, for the Mac:** turning parts is much smoother, and SOLIDWORKS uses less of the processor while it does nothing. On one M3 Pro, turning a small test part went from 3 to 12 pictures per second. After every picture SOLIDWORKS asks Wine about each of its 800 or so windows, about the network and about its message hooks, and Wine now answers all three much faster.

SOLIDWORKS should also no longer freeze while several of its threads work at once, which an add-in could set off. SOLIDWORKS Setup has a red **Force Quit** button for when SOLIDWORKS hangs or does not open again after you close it, a larger Open button, and **Check for updates**, which downloads the next version, closes, and opens it. The icon is new, on Linux too.

**New in 0.6.0, for the Mac:** SOLIDWORKS no longer keeps a processor core busy while it does nothing. It asked Wine about the network adapters of the Mac and never got past the ones without an address. There is also a [speed test](https://github.com/andrewhughes86/swlauncher/tree/main/mac/speed).

**New in 0.5.2, for Linux and Mac:** File > Open works. Before, SOLIDWORKS said "Invalid parameter." and did not open the file.

**New in 0.5.1:** the windows show their version, and the Mac script lists the installed and the new version.

**New in 0.5.0, for the Mac:** zooming with the trackpad is much calmer, and SOLIDWORKS Setup has a speed setting for it. To update, quit SOLIDWORKS and SOLIDWORKS Setup, paste the Terminal line below, and click **Update**.

| Computer | Download |
| --- | --- |
| **Linux:** Ubuntu 24.04, Pop!_OS 24.04, Debian 13 or later | `swlauncher_amd64.deb` |
| **Linux:** other distributions | `swlauncher-linux-x86_64.tar.gz` |
| **Mac:** Apple Silicon, macOS 15 or later | Use the Terminal line below |

On a Mac, open Terminal and paste this. It downloads **SOLIDWORKS Setup** and opens it:

```bash
curl -fsSL https://raw.githubusercontent.com/andrewhughes86/swlauncher/main/mac/install.sh -o /tmp/swl.sh && bash /tmp/swl.sh
```

`SOLIDWORKS-Setup-mac.zip` holds the same app. If you download it in a browser, macOS blocks it at first, because it has no paid Apple signature: allow it under System Settings > Privacy & Security > Open Anyway.

You need your own SOLIDWORKS for Makers subscription. No SOLIDWORKS files are included. The [README](https://github.com/andrewhughes86/swlauncher#readme) has the steps and the known limits.
