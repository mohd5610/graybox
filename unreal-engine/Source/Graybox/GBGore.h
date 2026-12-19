#pragma once
#include "CoreMinimal.h"
#include "GameFramework/Actor.h"
#include "GBGore.generated.h"

class UStaticMeshComponent;
class UPointLightComponent;
class UMaterialInstanceDynamic;

UCLASS()
class GRAYBOX_API AGrayboxGore : public AActor
{
	GENERATED_BODY()
public:
	AGrayboxGore();

	virtual void BeginPlay() override;
	virtual void Tick(float DeltaSeconds) override;

	void Spray(const FVector& Pos, const FVector& Dir, int32 Amount, float Speed = 1.f, float SpreadDeg = 38.f, float Size = 1.f);
	void StartPool(const FVector& Pos, float Size);
	void Gibs(const FVector& Pos, const FVector& Dir, int32 Count, float Speed = 4.f);
	void Explosion(const FVector& Pos, float Radius);
	void WallHit(const FVector& Pos, const FVector& Normal);
	void ClearAll();

	int32 DropCount() const { return ActiveDrops; }

private:
	struct FDrop { TObjectPtr<UStaticMeshComponent> Comp; FVector Vel; float Size = 1.f; bool bActive = false; float Age = 0.f; };
	struct FSplat { TObjectPtr<UStaticMeshComponent> Comp; bool bActive = false; };
	struct FPool { TObjectPtr<UStaticMeshComponent> Comp; FVector Pos; float Size = 0.f; float Target = 0.f; float Dur = 1.5f; float T = 0.f; bool bActive = false; };
	struct FGib { TObjectPtr<UStaticMeshComponent> Comp; FVector Vel; FVector AngVel; float Size = 6.f; bool bActive = false; float Life = 0.f; };
	struct FFlash { TObjectPtr<UPointLightComponent> Light; float T = 0.f; float Dur = 0.45f; float Intensity = 0.f; };

	UPROPERTY() TObjectPtr<USceneComponent> Root;
	UPROPERTY() TArray<TObjectPtr<UStaticMeshComponent>> PooledComps;
	UPROPERTY() TArray<TObjectPtr<UMaterialInstanceDynamic>> Mats;

	TArray<FDrop> Drops;
	TArray<FSplat> Splats;
	TArray<FPool> Pools;
	TArray<FGib> GibList;
	TArray<FFlash> Flashes;

	TObjectPtr<UMaterialInstanceDynamic> BloodMat;
	TObjectPtr<UMaterialInstanceDynamic> PoolMat;
	TObjectPtr<UMaterialInstanceDynamic> GibMat;
	TObjectPtr<UMaterialInstanceDynamic> HoleMat;
	TObjectPtr<UMaterialInstanceDynamic> DustMat;

	int32 ActiveDrops = 0;
	int32 NextDrop = 0, NextSplat = 0, NextPool = 0, NextGib = 0;

	void SpawnSplat(const FVector& Pos, float Size, bool bOnWall, const FVector& Normal);
};
