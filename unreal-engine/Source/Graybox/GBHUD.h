#pragma once
#include "CoreMinimal.h"
#include "GameFramework/HUD.h"
#include "GBHUD.generated.h"

UCLASS()
class GRAYBOX_API AGrayboxHUD : public AHUD
{
	GENERATED_BODY()
public:
	virtual void DrawHUD() override;
};
