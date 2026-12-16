-- Run with: cabal run / runhaskell (requires `GLFW-b`, `OpenGL`, `time`)
-- A self-rewriting GLSL fragment shader sculpted every frame by the prime
-- factorization of the current millisecond epoch timestamp.

import Control.Monad (unless, void, when)
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.List (group, intercalate)
import Data.Time.Clock.POSIX (getPOSIXTime)
import Foreign.C.String (withCString)
import Foreign.Marshal.Array (withArray)
import Foreign.Ptr (Ptr, nullPtr)
import Graphics.GL.Core33
import Graphics.GL.Types
import qualified Graphics.UI.GLFW as GLFW

-- | Prime factorization with multiplicity: [(prime, exponent)].
factorize :: Integer -> [(Integer, Int)]
factorize n0 = go (abs n0) 2
  where
    go n d
      | n <= 1         = []
      | d * d > n      = [(n, 1)]
      | n `mod` d == 0 = let (k, r) = peel n d 0 in (d, k) : go r (d + 2)
      | d == 2         = go n 3
      | otherwise      = go n (d + 2)

    peel x p k
      | x `mod` p == 0 = peel (x `div` p) p (k + 1)
      | otherwise      = (k, x)

-- | Synthesize a fresh GLSL fragment shader purely from prime factors.
-- Each (prime, exponent) pair injects a distinct harmonic lattice / mandala term
-- and modulates rotation, phase, and palette hue in the generated shader source.
synthesizeFragmentShader :: [(Integer, Int)] -> String
synthesizeFragmentShader factors = unlines
  [ "#version 330 core"
  , "in vec2 vUV;"
  , "out vec4 fragColor;"
  , "uniform vec2 uRes;"
  , ""
  , "vec3 palette(float t) {"
  , "  vec3 a = vec3(0.50, 0.50, 0.52);"
  , "  vec3 b = vec3(0.45, 0.42, 0.48);"
  , "  vec3 c = vec3(1.00, 1.00, 1.00);"
  , "  vec3 d = vec3(" ++ showPhase 0.0 ++ ", " ++ showPhase 0.33 ++ ", " ++ showPhase 0.67 ++ ");"
  , "  return a + b * cos(6.2831853 * (c * t + d));"
  , "}"
  , ""
  , "void main() {"
  , "  vec2 p = (gl_FragCoord.xy - 0.5 * uRes) / min(uRes.x, uRes.y);"
  , "  float field = 0.0;"
  , "  float weightSum = 0.0;"
  , termsCode
  , "  float norm = weightSum > 0.0001 ? field / weightSum : 0.0;"
  , "  float mosaic = abs(fract(norm * " ++ show (max 1 (length factors)) ++ ".0) - 0.5) * 2.0;"
  , "  float cellEdge = smoothstep(0.06, 0.0, abs(mosaic - 0.5));"
  , "  vec3 col = palette(norm * 0.65 + 0.5);"
  , "  col = mix(col, vec3(0.08, 0.09, 0.12), cellEdge * 0.55);"
  , "  fragColor = vec4(col, 1.0);"
  , "}"
  ]
  where
    safeFactors = if null factors then [(2, 1)] else factors
    totalExp    = sum (map snd safeFactors)
    baseAngle   = fromIntegral (fst (head safeFactors) `mod` 360) * 0.01745329

    showPhase :: Double -> String
    showPhase offset =
      let shift = (fromIntegral totalExp * 0.17) + offset
      in show (shift - fromIntegral (floor shift :: Integer))

    termsCode :: String
    termsCode = unlines $ zipWith mkTerm [0 :: Int ..] safeFactors

    mkTerm :: Int -> (Integer, Int) -> String
    mkTerm idx (prime, expn) =
      let kFreq  = fromIntegral ((prime `mod` 23) + 2) :: Double
          kExp   = fromIntegral expn :: Double
          theta  = baseAngle + fromIntegral idx * 0.78539816 + kExp * 0.31
          ca     = cos theta
          sa     = sin theta
          w      = 1.0 / fromIntegral (idx + 1)
          rotVar = "q" ++ show idx
          valVar = "m" ++ show idx
      in unlines
           [ "  mat2 r" ++ show idx ++ " = mat2(" ++ show ca ++ ", " ++ show (-sa) ++ ", " ++ show sa ++ ", " ++ show ca ++ ");"
           , "  vec2 " ++ rotVar ++ " = (r" ++ show idx ++ " * p) * " ++ show kFreq ++ ";"
           , "  float " ++ valVar ++ " = cos(" ++ rotVar ++ ".x * 3.14159265) * cos(" ++ rotVar ++ ".y * 3.14159265);"
           , "  " ++ valVar ++ " = sign(" ++ valVar ++ ") * pow(abs(" ++ valVar ++ "), " ++ show (max 0.35 (1.25 - 0.15 * kExp)) ++ ");"
           , "  field += " ++ show w ++ " * " ++ valVar ++ ";"
           , "  weightSum += " ++ show w ++ ";"
           ]

-- | Compile a single GLSL shader stage and return its OpenGL object handle.
compileShader :: GLenum -> String -> IO GLuint
compileShader shaderType src = do
  shader <- glCreateShader shaderType
  withCString src $ \cstr ->
    withArray [cstr] $ \cstrs ->
      glShaderSource shader 1 cstrs nullPtr
  glCompileShader shader
  pure shader

-- | Link vertex and fragment shaders into a complete shader program.
linkProgram :: String -> String -> IO GLuint
linkProgram vertSrc fragSrc = do
  vs <- compileShader GL_VERTEX_SHADER vertSrc
  fs <- compileShader GL_FRAGMENT_SHADER fragSrc
  prog <- glCreateProgram
  glAttachShader prog vs
  glAttachShader prog fs
  glLinkProgram prog
  glDeleteShader vs
  glDeleteShader fs
  pure prog

vertexShaderSource :: String
vertexShaderSource = unlines
  [ "#version 330 core"
  , "layout (location = 0) in vec2 aPos;"
  , "out vec2 vUV;"
  , "void main() {"
  , "  vUV = aPos * 0.5 + 0.5;"
  , "  gl_Position = vec4(aPos, 0.0, 1.0);"
  , "}"
  ]

-- | Build a fresh program whenever the prime factorization changes.
updateProgramIfChanged
  :: IORef [(Integer, Int)]
  -> IORef GLuint
  -> [(Integer, Int)]
  -> IO GLuint
updateProgramIfChanged prevRef progRef factors = do
  prev <- readIORef prevRef
  currProg <- readIORef progRef
  if prev == factors && currProg /= 0
    then pure currProg
    else do
      when (currProg /= 0) (glDeleteProgram currProg)
      let newFrag = synthesizeFragmentShader factors
      newProg <- linkProgram vertexShaderSource newFrag
      writeIORef prevRef factors
      writeIORef progRef newProg
      pure newProg

currentMillis :: IO Integer
currentMillis = do
  t <- getPOSIXTime
  pure (floor (realToFrac t * 1000.0 :: Double))

main :: IO ()
main = do
  ok <- GLFW.init
  when ok $ do
    GLFW.windowHint (GLFW.WindowHint'ContextVersionMajor 3)
    GLFW.windowHint (GLFW.WindowHint'ContextVersionMinor 3)
    GLFW.windowHint (GLFW.WindowHint'OpenGLProfile GLFW.OpenGLProfile'Core)
    mWin <- GLFW.createWindow 800 800 "Prime Timestamp Mosaic Shader" Nothing Nothing
    case mWin of
      Nothing -> GLFW.terminate
      Just win -> do
        GLFW.makeContextCurrent (Just win)
        GLFW.swapInterval 1

        vaoRef <- newIORef 0
        vboRef <- newIORef 0
        withArray [vaoRef] $ glGenVertexArrays 1
        withArray [vboRef] $ glGenBuffers 1
        vao <- readIORef vaoRef
        vbo <- readIORef vboRef

        glBindVertexArray vao
        glBindBuffer GL_ARRAY_BUFFER vbo
        let quadVerts :: [GLfloat]
            quadVerts = [-1, -1, 1, -1, -1, 1, -1, 1, 1, -1, 1, 1]
        withArray quadVerts $ \ptr ->
          glBufferData GL_ARRAY_BUFFER (fromIntegral (length quadVerts * 4)) (castPtr ptr) GL_STATIC_DRAW
        glEnableVertexAttribArray 0
        glVertexAttribPointer 0 2 GL_FLOAT GL_FALSE (2 * 4) nullPtr

        prevFactorsRef <- newIORef []
        progRef <- newIORef 0

        let loop = do
              shouldClose <- GLFW.windowShouldClose win
              unless shouldClose $ do
                GLFW.pollEvents
                (w, h) <- GLFW.getFramebufferSize win
                glViewport 0 0 (fromIntegral w) (fromIntegral h)

                ms <- currentMillis
                let factors = factorize ms
                prog <- updateProgramIfChanged prevFactorsRef progRef factors

                glClearColor 0.05 0.05 0.07 1.0
                glClear GL_COLOR_BUFFER_BIT

                glUseProgram prog
                withCString "uRes" $ \uName -> do
                  loc <- glGetUniformLocation prog uName
                  glUniform2f loc (fromIntegral w) (fromIntegral h)

                glBindVertexArray vao
                glDrawArrays GL_TRIANGLES 0 6
                glBindVertexArray 0

                GLFW.swapBuffers win
                loop

        loop
        prog <- readIORef progRef
        when (prog /= 0) (glDeleteProgram prog)
        withArray [vbo] $ glDeleteBuffers 1
        withArray [vao] $ glDeleteVertexArrays 1
        GLFW.destroyWindow win
        GLFW.terminate
  where
    castPtr = id
    _ = intercalate -- keep pure formatting helpers tidy