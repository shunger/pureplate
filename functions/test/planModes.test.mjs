import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {describe, it} from "node:test";
import {LIMITS, validatePlanRequest} from "../lib/utils/requestLimits.js";
import {buildPlanSystemPrompt, buildPlanUserPrompt} from "../lib/prompts/planPrompt.js";
import {buildEventSystemPrompt, buildEventUserPrompt} from "../lib/prompts/eventPrompt.js";
import {validateEventResponse, validatePlanResponse} from "../lib/utils/responseParser.js";

const sample = JSON.parse(
  readFileSync(new URL("./fixtures/samplePreferenceSummary.json", import.meta.url), "utf8")
);

function rejects(fn, messagePart) {
  assert.throws(fn, (err) => {
    assert.equal(err.code, "invalid-argument");
    if (messagePart) assert.match(err.message, messagePart);
    return true;
  });
}

const weekPlan = {
  feature: "quick_plan",
  days: 5,
  dayLabels: ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday"],
  mealType: "dinner",
  preferenceSummary: sample,
};

const weekend = {
  ...weekPlan,
  days: 2,
  dayLabels: ["Saturday", "Sunday"],
  mealTypes: ["dinner", "brunch", "lunch"],
};

const party = {
  feature: "event",
  mode: "event",
  event: {
    occasion: "Emma's 7th birthday",
    dateLabel: "Saturday, December 12",
    theme: "tacos",
    adults: 6,
    kids: 8,
    courses: [{course: "main", count: 1}, {course: "appetizer", count: 2}, {course: "dessert"}],
    budget: "budget",
    makeAhead: true,
    kidFriendly: true,
    notes: "One guest is gluten-free.",
  },
  preferenceSummary: sample,
};

const recipe = (name) => ({name, ingredients: [{name: "salt", quantity: 1}]});

describe("weekday plans (what shipped apps send)", () => {
  it("are unchanged: one meal a day and no mealTypes", () => {
    const request = validatePlanRequest(weekPlan);
    assert.equal(request.mealTypes, undefined);
    assert.equal(request.mode, undefined);
    const system = buildPlanSystemPrompt(false);
    assert.match(system, /Each day must have exactly one meal object/);
    assert.match(system, /"meal": \{/);
    assert.doesNotMatch(system, /"meals"/);
    assert.match(buildPlanUserPrompt(request), /Generate a 5-day dinner meal plan/);
  });

  it("finally pass the user's request and already-chosen meals to the model", () => {
    const request = validatePlanRequest({
      ...weekPlan,
      preferenceSummary: {...sample, user_request: "comfort food", recent_suggestions: ["Tacos"]},
    });
    const prompt = buildPlanUserPrompt(request);
    assert.match(prompt, /USER REQUEST[\s\S]*comfort food/);
    assert.match(prompt, /ALREADY CHOSEN \(do NOT suggest these again\): Tacos/);
  });

  it("reject a request the user typed that is too long", () => {
    rejects(() => validatePlanRequest({
      ...weekPlan,
      preferenceSummary: {...sample, user_request: "x".repeat(LIMITS.userMessageChars + 1)},
    }), /too long/);
  });
});

describe("weekend plans", () => {
  it("keep known meal types in the order a day runs", () => {
    assert.deepEqual(validatePlanRequest(weekend).mealTypes, ["brunch", "lunch", "dinner"]);
    assert.deepEqual(
      validatePlanRequest({...weekend, mealTypes: ["dinner", "midnight feast"]}).mealTypes,
      ["dinner"],
    );
    rejects(() => validatePlanRequest({...weekend, mealTypes: ["midnight feast"]}), /at least one meal/);
    rejects(() => validatePlanRequest({...weekend, mealTypes: "dinner"}), /at least one meal/);
  });

  it("cap the number of recipes in one plan", () => {
    rejects(() => validatePlanRequest({
      ...weekend,
      days: 4,
      dayLabels: [],
      mealTypes: ["breakfast", "lunch", "dinner", "snack"],
    }), /up to 12 meals/);
    assert.equal(validatePlanRequest({
      ...weekend,
      days: 3,
      mealTypes: ["breakfast", "brunch", "lunch", "dinner"],
    }).mealTypes.length, 4);
  });

  it("ask for a meals array per day", () => {
    const request = validatePlanRequest(weekend);
    assert.match(buildPlanSystemPrompt(true), /"meals": \[/);
    assert.match(buildPlanUserPrompt(request), /brunch, lunch, dinner each day/);
    assert.match(buildPlanUserPrompt(request), /Brunch is/);
  });

  it("validate each day's meals and fix unknown meal types by position", () => {
    const parsed = validatePlanResponse({
      plan: {days: [{meals: [{...recipe("Pancakes"), meal_type: "brunch"}, {...recipe("Soup"), meal_type: "supper"}]}]},
    }, ["brunch", "dinner"]);
    const meals = parsed.plan.days[0].meals;
    assert.deepEqual(meals.map((m) => m.meal_type), ["brunch", "dinner"]);
    assert.equal(meals[0].ingredients[0].quantity, "1");
    assert.equal(meals[1].servings, 4);
    assert.throws(() => validatePlanResponse({plan: {days: [{meal: recipe("x")}]}}, ["dinner"]));
  });
});

describe("event menus", () => {
  it("are validated into a one-day request", () => {
    const request = validatePlanRequest(party);
    assert.equal(request.mode, "event");
    assert.equal(request.days, 1);
    assert.deepEqual(request.event.courses, [
      {course: "appetizer", count: 2},
      {course: "main", count: 1},
      {course: "dessert", count: 1},
    ]);
    assert.equal(request.event.adults, 6);
    assert.equal(request.event.kidFriendly, true);
  });

  it("need a course and a guest, and cap the menu size", () => {
    rejects(() => validatePlanRequest({...party, event: {...party.event, courses: []}}), /at least one course/);
    rejects(() => validatePlanRequest({...party, event: {...party.event, adults: 0, kids: 0}}), /at least one guest/);
    rejects(() => validatePlanRequest({...party, event: undefined}), /event/);
    rejects(() => validatePlanRequest({
      ...party,
      event: {...party.event, courses: ["appetizer", "salad", "main", "side"].map((course) => ({course, count: 4}))},
    }), /up to 12 dishes/);
    rejects(() => validatePlanRequest({
      ...party,
      event: {...party.event, notes: "x".repeat(LIMITS.userMessageChars + 1)},
    }), /too long/);
  });

  it("put the guests, courses and options in the prompt", () => {
    const request = validatePlanRequest(party);
    const prompt = buildEventUserPrompt(request.event, request.preferenceSummary);
    assert.match(prompt, /Emma's 7th birthday/);
    assert.match(prompt, /6 adults and 8 kids/);
    assert.match(prompt, /- 2 appetizers\n- 1 main dish\n- 1 dessert/);
    assert.match(prompt, /Make-ahead friendly: YES/);
    assert.match(prompt, /Kid-friendly: YES/);
    assert.match(prompt, /Budget-friendly/);
    assert.match(prompt, /gluten-free/);
    assert.match(prompt, /exactly 4 dishes/);
    assert.match(buildEventSystemPrompt(), /"prep_timeline"/);
  });

  it("validate the menu and default missing fields", () => {
    const parsed = validateEventResponse({
      event: {
        dishes: [
          {...recipe("Churros"), course: "dessert", make_ahead: "Fry up to 2 hours ahead."},
          {...recipe("Tacos"), course: "entree"},
        ],
        prep_timeline: ["1 day before: make salsa", 3],
      },
    }, ["main", "dessert"]);
    assert.equal(parsed.event.title, "");
    assert.deepEqual(parsed.event.prep_timeline, ["1 day before: make salsa"]);
    assert.equal(parsed.event.dishes[1].course, "main");
    assert.equal(parsed.event.dishes[1].make_ahead, null);
    assert.throws(() => validateEventResponse({event: {dishes: []}}, ["main"]));
  });
});
