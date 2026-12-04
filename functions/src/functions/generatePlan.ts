import {onCall, HttpsError} from "firebase-functions/v2/https";
import {initializeApp, getApps} from "firebase-admin/app";
import {callBedrock, bedrockSecrets, HAIKU_MODEL_ID} from "../services/bedrockService";
import {checkKillSwitch} from "../middleware/killSwitch";
import {checkRateLimit} from "../middleware/rateLimiter";
import {buildPlanSystemPrompt, buildPlanUserPrompt} from "../prompts/planPrompt";
import {buildEventSystemPrompt, buildEventUserPrompt} from "../prompts/eventPrompt";
import {
  extractJson,
  validateEventResponse,
  validatePlanResponse,
} from "../utils/responseParser";
import {diffShoppingList} from "../utils/shoppingListDiffer";
import {validatePlanRequest} from "../utils/requestLimits";
import {Ingredient} from "../types";

if (getApps().length === 0) initializeApp();

export const generatePlan = onCall(
  {
    enforceAppCheck: true,
    // A 12-recipe weekend or event menu takes Haiku about two minutes.
    timeoutSeconds: 300,
    memory: "512MiB",
    secrets: bedrockSecrets,
  },
  async (request) => {
    // Auth check (skipped in emulator when no Auth emulator is running)
    const isEmulator = process.env.FUNCTIONS_EMULATOR === "true";
    if (!isEmulator && !request.auth) {
      throw new HttpsError("permission-denied", "Authentication required.");
    }

    // Kill switch
    console.log("generatePlan: checking kill switch");
    checkKillSwitch();

    // Validate and bound the input before charging quota, so a malformed or
    // oversized request doesn't use up the user's allowance.
    const data = validatePlanRequest(request.data);
    console.log("generatePlan: input days:", data.days);

    // Rate limit (skip in emulator without auth)
    const uid = request.auth?.uid ?? "emulator-test-user";
    console.log("generatePlan: checking rate limit for uid:", uid);
    const quota = await checkRateLimit(uid, "plan");

    const event = data.mode === "event" ? data.event : undefined;
    const courses = event?.courses.map((c) => c.course) ?? [];
    const systemPrompt = event ?
      buildEventSystemPrompt() :
      buildPlanSystemPrompt(Boolean(data.mealTypes?.length));
    const userPrompt = event ?
      buildEventUserPrompt(event, data.preferenceSummary) :
      buildPlanUserPrompt(data);

    // About 1,700 output tokens a recipe. A 5-day plan from a well-stocked
    // pantry ran past 4,096 and came back as cut-off JSON; 12,000 is the floor.
    const recipeCount = event ?
      event.courses.reduce((sum, c) => sum + c.count, 0) :
      data.days * (data.mealTypes?.length || 1);
    const maxTokens = Math.min(Math.max(12000, 1700 * recipeCount + 2000), 32000);

    let parsed: any;
    let attempts = 0;
    const maxAttempts = 2;

    while (attempts < maxAttempts) {
      attempts++;
      try {
        const temperature = attempts === 1 ? 0.3 : 0.1;
        console.log(`generatePlan: calling Bedrock attempt ${attempts}, temp=${temperature}`);
        const raw = await callBedrock(systemPrompt, userPrompt, {
          temperature,
          maxTokens,
          modelId: HAIKU_MODEL_ID,
        });
        console.log("generatePlan: Bedrock returned", raw.length, "chars");

        parsed = extractJson(raw);
        if (event) {
          parsed = validateEventResponse(parsed, courses);
          console.log("generatePlan: parsed", parsed.event.dishes.length, "dishes");
        } else {
          parsed = validatePlanResponse(parsed, data.mealTypes);
          console.log("generatePlan: parsed", parsed.plan.days.length, "days");
        }
        break;
      } catch (err: any) {
        console.error(`generatePlan: attempt ${attempts} failed:`, err.message || err);
        if (attempts >= maxAttempts) {
          if (err.message?.includes("timeout") || err.name === "TimeoutError") {
            throw new HttpsError("deadline-exceeded", "AI request timed out. Please try again.");
          }
          throw new HttpsError(
            "internal",
            "Failed to generate meal plan. Please try again."
          );
        }
        // Retry with lower temperature
      }
    }

    // Build shopping list by diffing recipe ingredients vs pantry
    const recipes: any[] = event ?
      parsed.event.dishes :
      parsed.plan.days.flatMap((day: any) => day.meals ?? [day.meal]);
    const allIngredients: Ingredient[] = [];
    for (const recipe of recipes) {
      if (recipe?.ingredients) allIngredients.push(...recipe.ingredients);
    }

    const shoppingList = diffShoppingList(
      allIngredients,
      data.preferenceSummary.pantry_items
    );

    if (event) {
      return {event: parsed.event, shopping_list: shoppingList, quota};
    }
    return {
      plan: parsed.plan,
      shopping_list: shoppingList,
      quota,
    };
  }
);
