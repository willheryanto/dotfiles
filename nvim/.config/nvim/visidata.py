# VisiData config for nvim's <leader>mv table viewer (lua/config/table_visidata.lua), loaded with --config.
from visidata import Sheet, drawcache_property


# With v (multiline) on, VisiData makes the cursor row as tall as the columns' height setting whatever its text needs;
# size it to the cursor row's wrapped text instead, up to that setting
@drawcache_property
def rowHeight(sheet):
    cols = sheet.visibleCols
    maxheight = max((c.height for c in cols), default=1)
    if maxheight <= 1 or sheet.cursorRow is None:
        return maxheight
    return max(1, min(maxheight, sheet.calc_height(sheet.cursorRow, maxheight=maxheight)))


Sheet.rowHeight = rowHeight
