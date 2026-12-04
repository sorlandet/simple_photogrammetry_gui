# COLMAP 3D Viewer

The offline component and parser worker are the published COLMAP 4.3.0.dev0
viewer assets from [8636cd0](https://github.com/colmap/colmap/tree/8636cd0/doc).
The original build filenames let the component locate its parser worker.
[Official embedding instructions](https://colmap.github.io/viewer.html#reusing-the-viewer).

The local wrapper opens the project's sparse model and fetches prepared images
as the user selects cameras or tracks. The app serves these files on loopback.
The bundled COLMAP and Three.js license notices are next to the viewer files.
