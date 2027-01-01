-- The Disarm archetype: the target puts away its weapon.
-- (hole disarm-drop :tags (magic combat) :sev polish) a disarmed weapon is unequipped, not dropped: nothing drops an item into the world yet.
local rt = require('skymod.rt')
local world = require('skymod.world')
local C = rt.class("ArchetypeDisarm", nil)

function C:OnEffectStart(target, caster)
  local weapon = world.Actor.GetEquippedWeapon(target)
  if weapon then world.Actor.UnequipItem(target, weapon) end
end

return C
