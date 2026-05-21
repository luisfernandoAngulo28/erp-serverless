# Reglas para flutter_gemma / MediaPipe — clases referenciadas pero no incluidas en el AAR
-dontwarn com.google.mediapipe.proto.CalculatorProfileProto$CalculatorProfile
-dontwarn com.google.mediapipe.proto.GraphTemplateProto$CalculatorGraphTemplate

# Mantener clases de MediaPipe usadas por flutter_gemma en tiempo de ejecución
-keep class com.google.mediapipe.** { *; }
-keep class com.google.flatbuffers.** { *; }
