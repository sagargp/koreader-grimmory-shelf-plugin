-- Add Grimmory Shelf Sync to the Tools menu in File Manager, after cloud storage item
-- Pattern based on syncthing.koplugin: https://github.com/jasonchoimtt/koreader-syncthing
local filemanager_order = require("ui/elements/filemanager_menu_order")

local pos = 1
for index, value in ipairs(filemanager_order.tools) do
    if value == "cloud_storage" then
        pos = index + 1
        break
    end
end

-- Insert both menu items after cloud_storage
table.insert(filemanager_order.tools, pos, "grimmory_shelf_sync")
table.insert(filemanager_order.tools, pos + 1, "grimmory_shelf_sync_configure")

