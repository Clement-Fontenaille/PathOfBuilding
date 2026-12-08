describe("Default effect of non-damaging ailments", function()
	before_each(function()
		newBuild()
		build.skillsTab:PasteSocketGroup("Slot: Weapon 1\nArc 20/0  1\n")
		build.configTab.input.enemyIsBoss = "None"
		build.configTab.input.customMods = "Adds 1000 to 3000 Lightning Damage to Spells\n50% chance to Shock"
		build.configTab.input.conditionEnemyShocked = true
	end)

	local function rebuild()
		build.configTab:BuildModList()
		runCallback("OnFrame")
	end

	it("uses the solved average Shock when the effect is left empty", function()
		rebuild()
		local output = build.calcsTab.mainOutput
		assert.is_true(output.CurrentShock > 0)
		assert.are.equals(output.CurrentShock, build.ailmentDefaults.conditionShockEffect)
	end)

	it("solves a fixed point: the Shock it applies is the Shock it inflicts", function()
		rebuild()
		local output = build.calcsTab.mainOutput
		local maximum = output.MaximumShock
		if output.CurrentShock < maximum then
			assert.is_true(math.abs(output.ShockEffectiveAverage - output.CurrentShock) <= 0.5)
		else
			assert.is_true(output.ShockEffectiveAverage >= maximum - 0.5)
		end
	end)

	it("shows the solved value as a placeholder", function()
		rebuild()
		local control = build.configTab.varControls.conditionShockEffect
		assert.are.equals(tostring(build.calcsTab.mainOutput.CurrentShock), control.placeholder)
	end)

	it("keeps an entered value", function()
		build.configTab.input.conditionShockEffect = 7
		rebuild()
		assert.are.equals(7, build.calcsTab.mainOutput.CurrentShock)
		assert.is_nil(build.ailmentDefaults)
	end)

	it("does nothing when the enemy is not set as Shocked", function()
		build.configTab.input.conditionEnemyShocked = false
		rebuild()
		assert.are.equals(0, build.calcsTab.mainOutput.CurrentShock or 0)
		assert.is_nil(build.ailmentDefaults)
	end)

	it("gives comparisons the same equilibrium as the sidebar", function()
		rebuild()
		local calcFunc, baseOutput = build.calcsTab:GetMiscCalculator()
		assert.are.equals(build.calcsTab.mainOutput.CurrentShock, baseOutput.CurrentShock)
		local unchanged = calcFunc({ conditions = { } })
		assert.are.equals(baseOutput.CurrentShock, unchanged.CurrentShock)
	end)
end)
