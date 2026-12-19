# The Play Console searches the app for a call to EdgeToEdge.enable, and shows a warning if there is none. Without
# this, R8 inlines and renames it.
-keep class androidx.activity.EdgeToEdge {
    public static *** enable*(...);
}
-keepnames class androidx.activity.ComponentActivity
-keepnames class androidx.activity.SystemBarStyle
