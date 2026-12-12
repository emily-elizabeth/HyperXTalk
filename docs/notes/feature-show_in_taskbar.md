# Hiding stacks from the taskbar

A new stack property, `showInTaskbar`, controls whether a stack's window
can have a taskbar button on Windows and Linux.

    set the showInTaskbar of stack "Tool Panel" to false

It defaults to true, which leaves each window's taskbar button as it
was before. Setting it to false keeps the window off the taskbar, and
takes effect immediately on an open window. The setting is saved with
the stack, so it carries through to standalone applications. Stack
files saved with it set to false open in older engines with the taskbar
button shown.

On macOS the property can be set and read but has no effect.
