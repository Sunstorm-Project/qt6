# Testing

## Solaris 7 SPARC

The Qt 6.11.0 package with serial QtGui raster painting was installed into an alternate root on Solaris 7 SPARC in QEMU. `pkgchk` and relocation checks passed.

The native CMake consumer passed QtCore home Trash, Core5Compat Big5 decoding, and QtNetwork loopback checks. It created an XCB widget through UiTools. An independent X11 pixel readback confirmed that the window contained more than one palette index on Xsun.

The packaged QtGui configuration sets `QT_FEATURE_qtgui_threadpool` to `-1`. QtCore thread support remains enabled.
