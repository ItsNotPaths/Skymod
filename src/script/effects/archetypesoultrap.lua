-- The Soul Trap archetype: a target that dies while the effect runs gives its soul to the caster.
local rt = require('skymod.rt')
local world = require('skymod.world')
local C = rt.class("ArchetypeSoulTrap", nil)

function C:OnEffectFinish(target, caster)
  if world.Actor.IsDead(target) then world.Actor.TrapSoul(caster, target) end
end

return C
