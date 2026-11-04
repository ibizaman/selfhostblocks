from nixos_render_docs import manual as _manual

_orig_build_sidebar = _manual.ManualHTMLRenderer._build_sidebar

def _patched_build_sidebar(self, toc):
    ancestors = set()
    t = toc
    while t is not None:
        key = t.target.id if t.open_id is None else t.open_id
        if key:
            ancestors.add(key)
        t = t.parent
    orig_open = self._sidebar_open
    self._sidebar_open = orig_open | frozenset(ancestors)
    result = _orig_build_sidebar(self, toc)
    self._sidebar_open = orig_open
    return result

_manual.ManualHTMLRenderer._build_sidebar = _patched_build_sidebar
