# OBD Coche

Aplicación nativa SwiftUI para iPhone que se conecta mediante Bluetooth Low Energy a un adaptador ELM327 y muestra datos OBD-II en directo.

## Requisitos

- iPhone 13 con iOS 27 o posterior.
- Xcode con el SDK de iOS 27.
- Adaptador ELM327 **Bluetooth LE** conectado al puerto OBD-II del coche.

## Abrir el proyecto

El proyecto usa [XcodeGen](https://github.com/yonaskolb/XcodeGen) para mantener la configuración legible.

1. Instala XcodeGen en un Mac.
2. Desde esta carpeta ejecuta `xcodegen generate`.
3. Abre `OBDCoche.xcodeproj` en Xcode, asigna tu equipo de firma y ejecuta la app en el iPhone.

Al conectar el ELM327, la app configura el adaptador y consulta los PIDs estándar compatibles. Los valores que la centralita no exponga no se muestran.

> El Bluetooth del simulador de iPhone no sirve para probar el ELM327: es necesario usar un dispositivo físico.
