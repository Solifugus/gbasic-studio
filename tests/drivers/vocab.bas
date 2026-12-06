' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' Every action a menu or the browser's context menu offers, one per line, for
' the `qt_wired` tripwire: an item the window builds with no handler attached
' is a dead button, and the window tiers only press the items they know of.
program main(args)
  load studio_ui
  for each a in studio_ui.menu_all()
    print "item " + a
  end for
  for each a in studio_ui.context_all()
    print "ctx " + a
  end for
end program
