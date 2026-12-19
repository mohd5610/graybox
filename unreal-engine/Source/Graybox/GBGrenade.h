#pragma once
#include "CoreMinimal.h"
#include "GameFramework/Actor.h"
#include "GBGrenade.generated.h"

class UStaticMeshComponent;

UCLASS()
class GRAYBOX_API AGrayboxGrenade : public AActor
{
	GENERATED_BODY()
public:
	AGrayboxGrenade();

	virtual void BeginPlay() override;
	virtual void Tick(float DeltaSeconds) override;

	void Init(const FVector& Pos, const FVector& Vel);

private:
	UPROPERTY() TObjectPtr<UStaticMeshComponent> Ball;
	float Fuse = 2.5f;
	bool bExploded = false;
};
