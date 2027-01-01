-- The Banish archetype: a summoned or raised target goes. The level cap is the effect's own
-- magichit.
local rt = require('skymod.rt')
local world = require('skymod.world')
local C = rt.class("ArchetypeBanish", nil)

function C:OnEffectStart(target, caster)
  if world.Actor.IsCommandedActor(target) then world.Actor.Kill(target, caster) end
end

return C
