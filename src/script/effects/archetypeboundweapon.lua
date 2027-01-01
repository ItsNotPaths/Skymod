-- The Bound Weapon archetype: its weapon appears in the target's hand until the effect ends.
local rt = require('skymod.rt')
local world = require('skymod.world')
local C = rt.class("ArchetypeBoundWeapon", nil)
C.__vars = { Weapon = rt.form("Weapon") }
C.__autoprop["weapon"] = "Weapon"

function C:OnEffectStart(target, caster)
  world.ObjectReference.AddItem(target, self.Weapon, 1, true)
  world.Actor.EquipItem(target, self.Weapon, false, true)
end

function C:OnEffectFinish(target, caster)
  world.ObjectReference.RemoveItem(target, self.Weapon, world.ObjectReference.GetItemCount(target, self.Weapon), true)
end

return C
