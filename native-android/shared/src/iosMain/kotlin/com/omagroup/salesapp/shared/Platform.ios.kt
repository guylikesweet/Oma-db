package com.omagroup.salesapp.shared

import platform.UIKit.UIDevice

actual fun platformName(): String = UIDevice.currentDevice.systemName
