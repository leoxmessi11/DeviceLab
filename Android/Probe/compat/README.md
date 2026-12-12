# Stand-ins for AndroidX and Kotlin helpers

Google's Play services client library (used for activity recognition) calls a handful of small helper methods from
AndroidX and the Kotlin standard library. Instead of downloading two more libraries, these files provide exactly the
methods it calls (found with `javap` on the reviewed library), written for this project. They are not Google's or
JetBrains' code. Fragment, dialog and notification helpers are left out: the library only uses them on screens this
app never opens (error dialogs for a missing or outdated Play services app).
