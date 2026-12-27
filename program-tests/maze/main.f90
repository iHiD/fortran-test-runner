program main
  use maze
  implicit none

  logical :: free

  call move()
  call turn_left()
  free = can_move()
  if (free) call move()
  print '(A)', "Finished"
end program
