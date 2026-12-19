using UnrealBuildTool;
using System.Collections.Generic;

public class GrayboxEditorTarget : TargetRules
{
	public GrayboxEditorTarget(TargetInfo Target) : base(Target)
	{
		Type = TargetType.Editor;
		DefaultBuildSettings = BuildSettingsVersion.Latest;
		IncludeOrderVersion = EngineIncludeOrderVersion.Latest;
		ExtraModuleNames.Add("Graybox");
	}
}
