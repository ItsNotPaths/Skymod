-- pex: oncontainerchanged ee2ced23
-- OnContainerChanged polled Utility.IsInMenuMode before swapping the heart armor. No script runs
-- inside a world-pausing menu (script-api.md section 7), so the poll always reads false the moment
-- this handler is running; the loop drops out with no clock.
local rt = require('skymod.rt')
local world = require('skymod.world')

local function trace(msg) world.Debug.Trace("briarheart: " .. msg) end

return function(C)
    function C:OnContainerChanged(akNewContainer, akOldContainer)
        local oldHost = rt.cast(akOldContainer, "actor")
        if oldHost and world.Actor.IsEquipped(oldHost, self.ArmorBriarHeart) then
            if world.ObjectReference.GetItemCount(oldHost, self.ArmorBriarHeartEmpty) < 1 then
                world.ObjectReference.AddItem(oldHost, self.ArmorBriarHeartEmpty, 1)
            end
            if not world.Actor.IsDead(oldHost) then
                world.Actor.Kill(oldHost, rt.cast(akNewContainer, "actor"))
            end
            world.Actor.EquipItem(oldHost, self.ArmorBriarHeartEmpty, true, true)
            world.Actor.UnequipItem(oldHost, self.ArmorBriarHeart, true, true)
        end

        local newHost = rt.cast(akNewContainer, "actor")
        if newHost and world.Actor.IsEquipped(newHost, self.ArmorBriarHeartEmpty) then
            if world.ObjectReference.GetItemCount(newHost, self.ArmorBriarHeart) < 1 then
                world.ObjectReference.AddItem(newHost, self.ArmorBriarHeart, 1)
            end
            if world.Actor.IsDead(newHost) and not world.Actor.IsEquipped(newHost, self.ArmorBriarHeart) then
                world.Actor.EquipItem(newHost, self.ArmorBriarHeart, true, true)
            end
        end
        trace("done, old " .. tostring(akOldContainer) .. " new " .. tostring(akNewContainer))
    end
end
