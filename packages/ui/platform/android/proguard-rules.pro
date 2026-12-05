# The native half finds this class and its methods by name.
-keep class org.vexlang.ui.Native {
    native <methods>;
    public static *** setBuffers(...);
    public static *** apply(...);
    public static *** requestFrame(...);
    public static *** measureText(...);
    public static *** measureControl(...);
    public static *** release(...);
    public static *** test*(...);
}
