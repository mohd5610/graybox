#pragma once
#include "CoreMinimal.h"
#include "GameFramework/Character.h"
#include "GBCharacter.generated.h"

class UCameraComponent;
class UStaticMeshComponent;
class UPointLightComponent;
class AGrayboxPerson;

UCLASS()
class GRAYBOX_API AGrayboxCharacter : public ACharacter
{
	GENERATED_BODY()
public:
	AGrayboxCharacter();

	virtual void BeginPlay() override;
	virtual void Tick(float DeltaSeconds) override;

	void SelectWeapon(int32 Index);
	int32 GetWeaponIndex() const { return Weapon; }
	int32 GetAmmo(int32 Index) const { return (Index >= 0 && Index < 2) ? Ammo[Index] : 0; }
	int32 GetMagSize(int32 Index) const { return (Index >= 0 && Index < 2) ? MagSize[Index] : 0; }
	float GetReloadFraction() const { return bReloading ? 1.f - (ReloadT / ReloadDur) : 0.f; }
	bool IsReloading() const { return bReloading; }
	bool IsFlying() const { return bFlying; }
	bool IsADS() const { return bADS; }
	static FString WeaponName(int32 Index);
	FVector GetViewModelMuzzleWorld() const;
	bool IsMenuMouse() const { return bMenuMouse; }
	void DebugFireOnce() { FireRifle(); }

private:
	UPROPERTY() TObjectPtr<UCameraComponent> Cam;
	UPROPERTY() TObjectPtr<USceneComponent> GunRoot;
	UPROPERTY() TArray<TObjectPtr<UStaticMeshComponent>> ViewComps;
	TArray<UStaticMeshComponent*> WeaponComps[3];
	UPROPERTY() TObjectPtr<UStaticMeshComponent> MuzzleFlash;
	UPROPERTY() TObjectPtr<UPointLightComponent> MuzzleLight;
	UPROPERTY() TObjectPtr<UStaticMeshComponent> HeldGrenade;

	int32 Weapon = 0;
	int32 Ammo[2] = { 30, 6 };
	int32 MagSize[2] = { 30, 6 };
	bool bReloading = false;
	float ReloadT = 0.f;
	float ReloadDur = 1.5f;
	float FireCD = 0.f;
	float SwitchT = 0.f;
	float FlashT = 0.f;
	float Spread = 0.f;
	float Kick = 0.f;
	float GrenadeCd = 0.f;
	float HeldHideT = 0.f;
	bool bFlying = false;
	bool bADS = false;
	bool bMenuMouse = false;
	bool bAIOn = true;
	float FlySpeed = 1000.f;
	float AdsAlpha = 0.f;
	float BobT = 0.f;

	void BuildViewModels();
	void HandleInput(float Dt);
	void UpdateMovement(float Dt);
	void UpdateView(float Dt);
	void StartReload();
	void TryFire();
	void FireRifle();
	void FireShotgun();
	void ThrowGrenade();
	bool TraceShot(const FVector& Dir, float Damage, float Impulse);
};
