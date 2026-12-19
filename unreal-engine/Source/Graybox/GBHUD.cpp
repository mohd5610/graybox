#include "GBHUD.h"
#include "GBCharacter.h"
#include "GBGameMode.h"
#include "GBPerson.h"
#include "Engine/Canvas.h"
#include "Engine/Engine.h"
#include "Engine/Font.h"
#include "GameFramework/PlayerController.h"

void AGrayboxHUD::DrawHUD()
{
	Super::DrawHUD();
	if (!Canvas) return;

	const float W = Canvas->SizeX;
	const float H = Canvas->SizeY;
	const float CX = W * 0.5f;
	const float CY = H * 0.5f;

	APlayerController* PC = GetOwningPlayerController();
	AGrayboxCharacter* Char = PC ? Cast<AGrayboxCharacter>(PC->GetPawn()) : nullptr;
	AGrayboxGameMode* GM = Cast<AGrayboxGameMode>(GetWorld()->GetAuthGameMode());
	UFont* Small = GEngine->GetSmallFont();
	UFont* Medium = GEngine->GetMediumFont();
	UFont* Large = GEngine->GetLargeFont();

	const FLinearColor Col(0.93f, 0.95f, 0.97f, 0.94f);
	const FLinearColor Dim(0.72f, 0.76f, 0.80f, 0.70f);
	const FLinearColor Acc(0.98f, 0.32f, 0.24f, 1.f);
	const FLinearColor Panel(0.04f, 0.05f, 0.065f, 0.65f);

	// ---- crosshair
	if (Char && !Char->IsADS())
	{
		const float Gap = 7.f;
		const float Len = 9.f;
		DrawLine(CX - Gap - Len, CY, CX - Gap, CY, Col, 2.f);
		DrawLine(CX + Gap, CY, CX + Gap + Len, CY, Col, 2.f);
		DrawLine(CX, CY - Gap - Len, CX, CY - Gap, Col, 2.f);
		DrawLine(CX, CY + Gap, CX, CY + Gap + Len, Col, 2.f);
	}
	else
	{
		DrawRect(FLinearColor(0.95f, 0.95f, 0.95f, 0.9f), CX - 1.5f, CY - 1.5f, 3.f, 3.f);
	}

	// ---- hit marker
	if (GM)
	{
		if (GM->HitMarkerT > 0.f || GM->KillMarkerT > 0.f)
		{
			const bool bKill = GM->KillMarkerT > 0.f;
			const FLinearColor MC = bKill ? FLinearColor(1.f, 0.15f, 0.12f, 1.f) : FLinearColor(1.f, 1.f, 1.f, 0.95f);
			const float S = bKill ? 14.f : 10.f;
			DrawLine(CX - S, CY - S, CX - 4, CY - 4, MC, 2.5f);
			DrawLine(CX + S, CY - S, CX + 4, CY - 4, MC, 2.5f);
			DrawLine(CX - S, CY + S, CX - 4, CY + 4, MC, 2.5f);
			DrawLine(CX + S, CY + S, CX + 4, CY + 4, MC, 2.5f);
		}
	}

	// ---- top-left title block
	DrawRect(Panel, 20.f, 20.f, 230.f, 78.f);
	DrawText(TEXT("GRAYBOX"), Col, 32.f, 26.f, Large, 1.f, false);
	if (GM)
	{
		int32 Alive = 0, Dead = 0;
		for (const TWeakObjectPtr<AGrayboxPerson>& P : GM->People)
		{
			if (P.IsValid()) { if (P->IsDead()) Dead++; else Alive++; }
		}
		DrawText(FString::Printf(TEXT("PEOPLE %d ALIVE  /  %d DOWN"), Alive, Dead), Dim, 32.f, 54.f, Small, 1.f, false);
		static const TCHAR* GoreN[3] = { TEXT("LOW"), TEXT("NORMAL"), TEXT("EXTREME") };
		DrawText(FString::Printf(TEXT("GORE  %s"), GoreN[FMath::Clamp(GM->GoreLevel, 0, 2)]), Dim, 32.f, 70.f, Small, 1.f, false);
	}

	// ---- bottom-left weapon / ammo panel
	if (Char)
	{
		const float PX = 22.f, PY = H - 126.f, PW = 300.f, PH = 104.f;
		DrawRect(Panel, PX, PY, PW, PH);
		DrawText(AGrayboxCharacter::WeaponName(Char->GetWeaponIndex()), Col, PX + 14.f, PY + 10.f, Medium, 1.f, false);

		FString AmmoStr;
		if (Char->GetWeaponIndex() == 2)
		{
			AmmoStr = TEXT("FRAG  x1");
		}
		else
		{
			AmmoStr = FString::Printf(TEXT("%02d / %02d"), Char->GetAmmo(Char->GetWeaponIndex()), Char->GetMagSize(Char->GetWeaponIndex()));
		}
		DrawText(AmmoStr, Col, PX + 14.f, PY + 34.f, Large, 1.f, false);

		if (Char->IsReloading())
		{
			const float F = Char->GetReloadFraction();
			DrawRect(FLinearColor(1, 1, 1, 0.15f), PX + 14.f, PY + 64.f, 130.f, 6.f);
			DrawRect(Acc, PX + 14.f, PY + 64.f, 130.f * F, 6.f);
			DrawText(TEXT("RELOADING"), Dim, PX + 152.f, PY + 59.f, Small, 1.f, false);
		}

		const TCHAR* Slots[3] = { TEXT("1 RIFLE"), TEXT("2 SHOTGUN"), TEXT("3 GRENADE") };
		for (int32 i = 0; i < 3; ++i)
		{
			const float SX = PX + 14.f + i * 92.f;
			const bool bActive = Char->GetWeaponIndex() == i;
			DrawText(Slots[i], bActive ? Acc : Dim, SX, PY + 82.f, Small, 1.f, false);
		}
	}

	// ---- top-right kill feed
	if (GM)
	{
		float FY = 26.f;
		for (int32 i = GM->Feed.Num() - 1; i >= 0; --i)
		{
			const AGrayboxGameMode::FFeed& F = GM->Feed[i];
			const float Age = GM->GetWorldTime() - F.T;
			if (Age > 6.f) continue;
			const float A = FMath::Clamp(1.f - (Age - 4.5f) / 1.5f, 0.f, 1.f);
			FString Line = F.Sub.IsEmpty() ? F.Text : F.Text + TEXT("  ") + F.Sub;
			const float TW = Line.Len() * 8.f;
			DrawText(Line, FLinearColor(0.95f, 0.33f, 0.26f, A), W - 26.f - TW, FY, Medium, 1.f, false);
			FY += 22.f;
		}
	}

	// ---- bottom-right controls hint
	{
		const TCHAR* Hints[3] = {
			TEXT("G SPAWN   X CLEAR   C CLEAN   T PEOPLE   B GORE   V FLY"),
			TEXT("1 RIFLE   2 SHOTGUN   3 GRENADE   R RELOAD   RMB AIM"),
			TEXT("ESC RELEASE MOUSE   -   WASD MOVE   SHIFT SPRINT   SPACE JUMP")
		};
		for (int32 i = 0; i < 3; ++i)
		{
			const FString S(Hints[i]);
			const float TW = S.Len() * 7.2f;
			DrawText(S, FLinearColor(0.75f, 0.78f, 0.82f, 0.55f), W - 24.f - TW, H - 86.f + i * 20.f, Small, 1.f, false);
		}
	}

	// ---- fly-mode badge
	if (Char && Char->IsFlying())
	{
		DrawText(TEXT("FLY MODE  -  WHEEL SPEED  -  SPACE UP  /  CTRL DOWN"), FLinearColor(0.95f, 0.75f, 0.25f, 0.9f), CX - 220.f, H * 0.16f, Small, 1.f, false);
	}

	// ---- paused overlay
	if (Char && Char->IsMenuMouse())
	{
		DrawRect(FLinearColor(0.f, 0.f, 0.f, 0.45f), 0.f, 0.f, W, H);
		DrawText(TEXT("PAUSED"), Col, CX - 60.f, CY - 30.f, Large, 1.4f, false);
		DrawText(TEXT("CLICK TO CAPTURE THE MOUSE AGAIN"), Dim, CX - 140.f, CY + 20.f, Medium, 1.f, false);
	}
}
