inductive K1 (u v : Level) : Type (imax (imax u v) 1) where
  | mk0 : Type 0 → K1 u v
