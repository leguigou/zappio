# libVLC appelle ces classes depuis son code natif : R8 ne doit ni les
# renommer ni les supprimer.
-keep class org.videolan.libvlc.** { *; }
