inductive K5 (u v : Level) : Type (imax (imax u v) 1) where
  | mk4 : Type (max (v+1) 1) → K5 u v
