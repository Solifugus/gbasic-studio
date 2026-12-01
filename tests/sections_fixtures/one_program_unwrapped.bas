program main(args)
  x = 1
  print x

  function helper(n)
    return n
  end function
  '' prose in the body
  y = helper(x)
end program

function outside(v)
  return v
end function
