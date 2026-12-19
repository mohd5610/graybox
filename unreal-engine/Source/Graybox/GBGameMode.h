#pragma once
#include "CoreMinimal.h"
#include "GameFramework/GameModeBase.h"
#include "GBGameMode.generated.h"

class AGrayboxArena;
class AGrayboxGore;
class AGrayboxPerson;
class AGrayboxCharacter;

UCLASS()
class GRAYBOX_API AGrayboxGameMode : public AGameModeBase
{
	GENERATED_BODY()
public:
	AGrayboxGameMode();

	virtual void BeginPlay() override;
	virtual void Tick(float DeltaSeconds) override;

	AGrayboxPerson* SpawnPerson(const FVector& Pos, bool bAI, const FLinearColor& Tint = FLinearColor(0.5f, 0.51f, 0.54f), float Yaw = 0.f);
	void SpawnPersonInFront(AGrayboxCharacter* Player);
	void ClearPeople();
	void NotifyPersonDied(AGrayboxPerson* Person, const FString& Reason);
	void ReportShot(const FVector& From, const FVector& To);
	void ExplodeAt(const FVector& Pos, float Radius, float Power);
	void AddFeed(const FString& Text, const FString& Sub = FString());
	void NotifyShotHit(bool bKill);

	AGrayboxArena* GetArena() const { return Arena; }
	AGrayboxGore* GetGore() const { return Gore; }
	float GetWorldTime() const { return WorldTime; }

	int32 GoreLevel = 2; // 0 low, 1 normal, 2 extreme
	float HitMarkerT = 0.f;
	float KillMarkerT = 0.f;

	struct FFeed { FString Text; FString Sub; float T = 0.f; };
	TArray<FFeed> Feed;
	TArray<TWeakObjectPtr<AGrayboxPerson>> People;

private:
	UPROPERTY() TObjectPtr<AGrayboxArena> Arena;
	UPROPERTY() TObjectPtr<AGrayboxGore> Gore;
	float WorldTime = 0.f;
	bool bGBTest = false;
	float TestT = 0.f;
	int32 TestStage = 0;
	TWeakObjectPtr<AGrayboxPerson> TestPerson;
	int32 SpawnCounter = 0;
	void CleanupTemplateActors();
};
