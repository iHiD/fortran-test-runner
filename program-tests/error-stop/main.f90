program main
  use maze
  implicit none

  call move()
  call check(5)
contains
  subroutine check(steps)
    integer, intent(in) :: steps

    if (steps > 3) error stop "Too many steps"
  end subroutine
end program
