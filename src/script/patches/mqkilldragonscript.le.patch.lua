-- pex: deathsequence 13bbd8a5
-- LE without Dragonborn: DeathSequence(dragonRef) waited through about twenty beats and always gave
-- the soul to the player. It now starts the run on the dragon's own dragonActorSCRIPT.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
    function C:DeathSequence(dragon)
        if world.Actor.IsInFaction(dragon, self.NoDragonAbsorb) then return end
        local d = rt.cast(dragon, "dragonactorscript")
        if d == nil then
            world.Debug.Trace("DeathSequence: " .. tostring(dragon) .. " has no dragonActorSCRIPT")
            return
        end
        rt.call(d, "BeginDeathSequence", self)
    end
end
