/**
 * Extracts and parses JSON from LLM output that may contain markdown fences
 * or other non-JSON preamble/postamble text.
 */
export function extractJson<T>(raw: string): T {
  let text = raw.trim();

  // Strip markdown code fences
  const fenceMatch = text.match(/```(?:json)?\s*([\s\S]*?)```/);
  if (fenceMatch) {
    text = fenceMatch[1].trim();
  }

  // Try direct parse first
  try {
    return JSON.parse(text) as T;
  } catch {
    // Find the first { or [ and last } or ]
    const firstBrace = text.indexOf("{");
    const firstBracket = text.indexOf("[");
    let start: number;

    if (firstBrace === -1 && firstBracket === -1) {
      throw new Error("No JSON object or array found in response");
    } else if (firstBrace === -1) {
      start = firstBracket;
    } else if (firstBracket === -1) {
      start = firstBrace;
    } else {
      start = Math.min(firstBrace, firstBracket);
    }

    const isArray = text[start] === "[";
    const closeChar = isArray ? "]" : "}";
    const lastClose = text.lastIndexOf(closeChar);

    if (lastClose === -1 || lastClose <= start) {
      throw new Error("Malformed JSON in response");
    }

    const jsonStr = text.substring(start, lastClose + 1);
    return JSON.parse(jsonStr) as T;
  }
}

/**
 * Validates that a parsed plan response has the required structure.
 * Applies defaults for missing optional fields.
 */
export function validatePlanResponse(data: any, mealTypes?: string[]): any {
  if (!data.plan || !Array.isArray(data.plan.days)) {
    throw new Error("Response missing plan.days array");
  }

  for (const day of data.plan.days) {
    if (mealTypes?.length) {
      if (!Array.isArray(day.meals) || day.meals.length === 0) {
        throw new Error("Each day must have a meals array");
      }
      day.meals.forEach((meal: any, i: number) => {
        if (!mealTypes.includes(meal?.meal_type)) {
          meal.meal_type = mealTypes[Math.min(i, mealTypes.length - 1)];
        }
        applyRecipeDefaults(meal);
      });
      continue;
    }
    applyRecipeDefaults(day.meal);
  }

  return data;
}

/** Validates an event menu and applies defaults. */
export function validateEventResponse(data: any, courses: string[]): any {
  const event = data?.event;
  if (!event || !Array.isArray(event.dishes) || event.dishes.length === 0) {
    throw new Error("Response missing event.dishes array");
  }
  event.title = typeof event.title === "string" ? event.title : "";
  event.prep_timeline = Array.isArray(event.prep_timeline) ?
    event.prep_timeline.filter((s: unknown) => typeof s === "string") :
    [];
  for (const dish of event.dishes) {
    applyRecipeDefaults(dish);
    if (!courses.includes(dish.course)) dish.course = courses.includes("main") ? "main" : courses[0];
    dish.make_ahead = typeof dish.make_ahead === "string" ? dish.make_ahead : null;
  }
  return data;
}

function applyRecipeDefaults(meal: any): void {
  if (!meal || !meal.name) {
    throw new Error("Each day must have a meal with a name");
  }
  meal.prep_time = meal.prep_time ?? 0;
  meal.cook_time = meal.cook_time ?? 0;
  meal.servings = meal.servings ?? 4;
  meal.ingredients = meal.ingredients ?? [];
  meal.instructions = meal.instructions ?? [];

  for (const ing of meal.ingredients) {
    ing.quantity = String(ing.quantity ?? "");
    ing.optional = ing.optional ?? false;
  }

  for (let i = 0; i < meal.instructions.length; i++) {
    meal.instructions[i].step_number =
      meal.instructions[i].step_number ?? i + 1;
  }
}

/**
 * Validates chat response structure and applies defaults.
 */
export function validateChatResponse(data: any): any {
  data.responseText = data.responseText ?? "";
  data.recipes = data.recipes ?? [];

  for (const recipe of data.recipes) {
    recipe.id = recipe.id ?? "";
    recipe.name = recipe.name ?? "Untitled Recipe";
    recipe.from_photo = recipe.from_photo === true;
    recipe.credit = typeof recipe.credit === "string" && recipe.credit.trim() ?
      recipe.credit.trim().slice(0, 80) :
      null;
    recipe.prep_time = recipe.prep_time ?? 0;
    recipe.cook_time = recipe.cook_time ?? 0;
    recipe.servings = recipe.servings ?? 4;
    recipe.ingredients = recipe.ingredients ?? [];
    recipe.instructions = recipe.instructions ?? [];

    for (const ing of recipe.ingredients) {
      ing.quantity = String(ing.quantity ?? "");
      ing.optional = ing.optional ?? false;
    }

    for (let i = 0; i < recipe.instructions.length; i++) {
      recipe.instructions[i].step_number =
        recipe.instructions[i].step_number ?? i + 1;
    }
  }

  return data;
}
