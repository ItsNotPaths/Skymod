-- The Command Summoned archetype: the caster takes over a summoned or raised target until the
-- effect ends.
local rt = require('skymod.rt')
local world = require('skymod.world')
local C = rt.class("ArchetypeCommandSummoned", nil)

function C:OnEffectStart(target, caster)
  if world.Actor.IsCommandedActor(target) then world.ActiveMagicEffect.Command(self, target) end
end

return C
