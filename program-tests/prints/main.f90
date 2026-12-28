module helpers
  implicit none
contains
  subroutine shout(text)
    character(len=*), intent(in) :: text
    print '(A)', text // "!"
  end subroutine
end module

program main
  use maze
  use helpers
  implicit none

  integer :: i

  print *, "start", 3
  do i = 1, 2
    write (*, '(A,I0)') "i=", i
    call move()
  end do
  call shout("hello")
  write (*, '(A)', advance='no') "a" // achar(9) // "b "
  print '(A)', "done\"
end program
