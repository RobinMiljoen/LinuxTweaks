// Run once by wallpaper.py: prints the active window and the mouse position, then exits.
var w = workspace.activeWindow;
var c = workspace.cursorPos;
print("LT " + JSON.stringify({
  pid: w ? w.pid : 0,
  cls: w ? w.resourceClass : "",
  full: w ? w.fullScreen : false,
  x: c.x, y: c.y
}));
