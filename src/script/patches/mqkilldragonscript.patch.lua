-- pex: deathsequence e71b714a 8b4076fc
-- DeathSequence waited through about twenty beats per dying dragon. It now picks the variant and
-- starts the run on the dragon's own dragonActorSCRIPT. MQ06DeathSequence keeps its S6 split form.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
    function C:DeathSequence(dragon, absorber, miraakAppears)
        local player = world.Game.GetPlayer()
        if rt.call(player, "IsInLocation", self.DLC2ApocryphaLocation) or world.ObjectReference.GetWorldSpace(player) == self.DLC2ApocryphaWorld then
            if absorber == nil then
                self:MQ06DeathSequence(dragon, self.DLC2MiraakMQ06Ref, false)
                return
            end
        else
            if absorber == nil then absorber = player end
            if miraakAppears then
                rt.call(self.DLC2SoulSteal, "MiraakAppears", dragon)
                return
            end
        end
        if world.Actor.IsInFaction(dragon, self.NoDragonAbsorb) then return end
        local d = rt.cast(dragon, "dragonactorscript")
        if d == nil then
            world.Debug.Trace("DeathSequence: " .. tostring(dragon) .. " has no dragonActorSCRIPT")
            return
        end
        rt.call(d, "BeginDeathSequence", self, absorber)
    end
end
