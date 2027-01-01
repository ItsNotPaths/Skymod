-- The Cure Poison archetype: every poison on the target ends.
local rt = require('skymod.rt')
local world = require('skymod.world')
local C = rt.class("ArchetypeCurePoison", nil)

function C:OnEffectStart(target, caster) world.Actor.DispelTagged(target, "poison") end

return C
