using UnrealBuildTool;
using System.Collections.Generic;

public class GrayboxTarget : TargetRules
{
	public GrayboxTarget(TargetInfo Target) : base(Target)
	{
		Type = TargetType.Game;
		DefaultBuildSettings = BuildSettingsVersion.Latest;
		IncludeOrderVersion = EngineIncludeOrderVersion.Latest;
		ExtraModuleNames.Add("Graybox");
	}
}
