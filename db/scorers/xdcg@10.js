const k = 10; // @Rank
const discount = 0.6; // each position weighs 0.6 times the one before
let gained = 0;
let possible = 0;
for (let i = 0; i < k; i++) {
  const weight = Math.pow(discount, i);
  possible += weight * max; // max is the maximum possible rating for the scorer
  if (hasDocRating(i)) {
    gained += weight * docRating(i); // unrated or missing counts as 0
  }
}
setScore(gained / possible);
