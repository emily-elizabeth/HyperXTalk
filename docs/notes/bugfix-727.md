# Linux: "show ... in finder" no longer runs commands hidden in a file name (security)

On Linux, `show <file> in finder` built shell commands with the file's path
inside double quotes and ran them with `system()`. A file name holding a
quote, a `$( )` or a backquote broke out of the quotes, and whatever
followed ran as shell commands with the user's rights: a script that
revealed a file it was given (from a download, an archive or another user)
could run commands the file's name carried.

Each program is now started directly, with the path as one argument of its
own, so no shell ever reads the file name. Which file manager is asked, and
in what order, is unchanged: Nemo on Cinnamon and MATE, Thunar on XFCE, then
the desktop's FileManager1 D-Bus service, then Nautilus or Dolphin, and
`xdg-open` on the folder as a last resort.

Two small differences: the file reaches the D-Bus service as a properly
percent-encoded `file:` URI (a name with `#`, `%` or a space in it is now
always the right file), and for a file at the top of the disk the last
resort opens `/` where it used to be given an empty folder name.
