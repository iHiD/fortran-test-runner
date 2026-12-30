program main
  use maze
  implicit none

  integer :: i, total

  total = 0
  do i = 1, 20000
    total = total + 1
  end do
  call move()
end program
