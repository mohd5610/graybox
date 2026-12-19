#pragma once
#include "CoreMinimal.h"
#include "GameFramework/Actor.h"
#include "GBPerson.generated.h"

class UStaticMeshComponent;
class UPhysicsConstraintComponent;
class UPrimitiveComponent;
class UMaterialInstanceDynamic;

UCLASS()
class GRAYBOX_API AGrayboxPerson : public AActor
{
	GENERATED_BODY()
public:
	AGrayboxPerson();

	virtual void Tick(float DeltaSeconds) override;

	void InitPerson(int32 Seed, bool bAI, const FLinearColor& Tint);
	void TakeHit(int32 PartIdx, const FVector& WorldPos, const FVector& Dir, float Damage, float Impulse = 1.0f);
	void Blast(const FVector& Center, float Radius, float Power = 1.0f);
	void SetAI(bool bOn);
	void OnNoise(const FVector& From, float RadiusMeters, bool bLoud);
	int32 PartFromComponent(const UPrimitiveComponent* Comp) const;
	bool IsDead() const { return bDead; }
	bool IsPhysical() const { return bPhysical; }
	int32 NumParts() const { return 15; }
	FVector GetChest() const;

	static FString PartName(int32 Index);

	FString DeathReason;

private:
	enum { P_PELVIS = 0, P_TORSO, P_HEAD, P_UPPERARM_L, P_UPPERARM_R, P_FOREARM_L, P_FOREARM_R, P_HAND_L, P_HAND_R, P_THIGH_L, P_THIGH_R, P_SHIN_L, P_SHIN_R, P_FOOT_L, P_FOOT_R, P_NUM = 15 };

	UPROPERTY() TObjectPtr<USceneComponent> Root;
	UPROPERTY() TArray<TObjectPtr<UStaticMeshComponent>> PartComps;
	UPROPERTY() TArray<TObjectPtr<UPhysicsConstraintComponent>> JointComps;
	UPROPERTY() TArray<TObjectPtr<UStaticMeshComponent>> WoundComps;
	UPROPERTY() TObjectPtr<UMaterialInstanceDynamic> SkinMat;
	UPROPERTY() TObjectPtr<UMaterialInstanceDynamic> WoundMat;
	UPROPERTY() TObjectPtr<UMaterialInstanceDynamic> VisorMat;

	// part definitions
	float Height = 1.f;
	float Build = 1.f;
	int32 Parent[P_NUM];
	FVector LPos[P_NUM];     // local position on standing body (cm)
	FVector LSize[P_NUM];    // box size (cm)
	FVector LPivot[P_NUM];   // joint position in local space (cm)
	float HP[P_NUM];
	float MaxHP[P_NUM];
	float MassKg[P_NUM];
	bool bDetached[P_NUM];
	bool bDestroyed[P_NUM];

	// body state
	FVector RootPos = FVector::ZeroVector;
	float RootYaw = 0.f;
	bool bDead = false;
	bool bPhysical = false;
	bool bDownTimerActive = false;
	float DownTime = 0.f;
	float Clock = 0.f;
	float WalkPhase = 0.f;
	float WalkSpeed = 0.f;
	float BodyHeight = 175.f;

	// damage accumulators
	float TorsoAccum = 0.f;
	float PelvisAccum = 0.f;
	float LegAccum[2] = { 0.f, 0.f };
	TArray<float> LegHits[2];
	float StaggerT = 0.f;
	FVector StaggerDir = FVector::ZeroVector;

	// AI
	bool bAIEnabled = false;
	FVector AIDir = FVector::ForwardVector;
	float AISpeed = 0.f;
	float AITimer = 0.f;
	float AIFleeT = 0.f;
	FVector AIFleeDir = FVector::ForwardVector;
	int32 AIRandSeed = 1;
	float WalkBob = 0.f;

	// wounds / gore
	int32 MaxWounds = 40;
	int32 NextWound = 0;
	int32 WoundCount = 0;

	// misc
	float DropTimer = 0.f;

	void BuildParts(const FLinearColor& Tint);
	void ApplyPose(float Dt);
	void GoPhysical();
	void Sever(int32 Part, const FVector& Dir, float Push);
	void Collapse(const FString& Reason, int32 CausePart, const FVector& Dir, float Dmg);
	void OnPartDestroyed(int32 Part, const FVector& WorldPos, const FVector& Dir, float Dmg);
	void AddWound(int32 Part, const FVector& WorldPos, const FVector& Dir);
	void RegisterHitReaction(int32 Part, const FVector& WorldPos, const FVector& Dir, float Dmg);
	void UpdateAI(float Dt);
	float RandRange(float A, float B);
};
