-keep class com.eightbitsleep.plugin.EightBitSleep { public <init>(org.godotengine.godot.Godot); }
-keepclassmembers class com.eightbitsleep.plugin.EightBitSleep {
    @org.godotengine.godot.plugin.UsedByGodot <methods>;
}
